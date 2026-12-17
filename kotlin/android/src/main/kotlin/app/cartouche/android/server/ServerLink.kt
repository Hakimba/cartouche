// SPDX-License-Identifier: GPL-3.0-or-later
package app.cartouche.android.server

import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Base64
import app.cartouche.android.storage.StateFile
import app.cartouche.core.server.Grants
import app.cartouche.core.server.ServerAddress
import app.cartouche.core.server.Token
import app.cartouche.wire.storage.StateFile
import app.cartouche.wire.storage.StorageFailure
import app.cartouche.wire.storage.orUnreadable
import arrow.core.Either
import arrow.core.None
import arrow.core.Option
import arrow.core.Some
import arrow.core.flatMap
import arrow.core.getOrElse
import arrow.core.getOrNone
import arrow.core.toOption
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json
import java.io.File
import java.security.KeyStore
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

/** The game server the device is paired with: its [address], the [token] it gave, the device's id there and what it granted. */
internal data class PairedServer(val address: ServerAddress, val token: Token, val device: String, val grants: Grants)

/** Turns bytes into what is stored and back; [open] gives none for bytes it did not seal, or sealed with a key since lost. */
internal interface Sealer {
    fun seal(plain: ByteArray): ByteArray

    fun open(sealed: ByteArray): Option<ByteArray>
}

/**
 * AES-GCM under a key the Android Keystore makes and keeps: the key never leaves it, so a copy of the file is
 * unreadable anywhere else. Each seal has its own nonce, stored before the bytes.
 */
internal class KeystoreSealer : Sealer {
    override fun seal(plain: ByteArray): ByteArray {
        val cipher = Cipher.getInstance(TRANSFORMATION).apply { init(Cipher.ENCRYPT_MODE, key()) }
        return cipher.iv + cipher.doFinal(plain)
    }

    // Short bytes throw IllegalArgumentException, not a GeneralSecurityException.
    override fun open(sealed: ByteArray): Option<ByteArray> = Either
        .catch {
            val cipher = Cipher.getInstance(TRANSFORMATION)
            cipher.init(Cipher.DECRYPT_MODE, key(), GCMParameterSpec(TAG_BITS, sealed, 0, NONCE_BYTES))
            cipher.doFinal(sealed, NONCE_BYTES, sealed.size - NONCE_BYTES)
        }.getOrNone()

    private fun key(): SecretKey {
        val store = KeyStore.getInstance(KEYSTORE).apply { load(null) }
        return (store.getKey(ALIAS, null) as? SecretKey).toOption().getOrElse {
            KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, KEYSTORE).run {
                init(
                    KeyGenParameterSpec
                        .Builder(ALIAS, KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
                        .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                        .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                        .build(),
                )
                generateKey()
            }
        }
    }

    private companion object {
        const val KEYSTORE = "AndroidKeyStore"
        const val ALIAS = "cartouche-server"
        const val TRANSFORMATION = "AES/GCM/NoPadding"
        const val NONCE_BYTES = 12
        const val TAG_BITS = 128
    }
}

/**
 * The paired server, stored sealed by [sealer] in `remote/server` of the app's private storage (which Android backs up
 * nowhere: `allowBackup` is off, and the data extraction rules leave `remote/` out of device transfers). A file that
 * cannot be opened, made on another device or with a key since lost, is no server: the player pairs again.
 */
internal class ServerLinkStore(folder: File, private val sealer: Sealer) {
    private val file =
        StateFile<Option<PairedServer>>(
            File(folder, "remote/server"),
            None,
            { text -> decoded(text).orUnreadable() },
            { stored ->
                stored.fold({
                    ""
                }) {
                    Base64.encodeToString(
                        sealer.seal(json.encodeToString(Stored.serializer(), Stored.of(it)).encodeToByteArray()),
                        Base64.NO_WRAP,
                    )
                }
            },
        )

    fun get(): Option<PairedServer> = file.get()

    /** Kept sealed; a Keystore that refuses to seal is a storage failure. */
    fun set(server: PairedServer): Either<StorageFailure, Unit> = Either
        .catch {
            file.set(
                Some(server),
            )
        }.mapLeft { StorageFailure.Unavailable("sealing failed: ${it.javaClass.simpleName}") }
        .flatMap { it }

    fun forget(): Unit = file.clear()

    private fun decoded(text: String): Option<Option<PairedServer>> = Either
        .catch { Base64.decode(text, Base64.NO_WRAP) }
        .getOrNone()
        .flatMap(sealer::open)
        .flatMap { Either.catch { json.decodeFromString(Stored.serializer(), it.decodeToString()) }.getOrNone() }
        .flatMap(Stored::paired)
        .map(::Some)

    @Serializable
    private class Stored(val address: String, val token: String, val device: String, val scopes: List<String>) {
        fun paired(): Option<PairedServer> = ServerAddress.parse(address).getOrNone().map {
            PairedServer(it, Token(token), device, Grants(scopes.toSet()))
        }

        companion object {
            fun of(server: PairedServer) =
                Stored(server.address.toString(), server.token.secret, server.device, server.grants.scopes.sorted())
        }
    }

    private companion object {
        val json = Json
    }
}
