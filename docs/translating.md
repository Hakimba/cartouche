# Translating

Cartouche is written in English. Each other language is one file in `app/locale/`, in the
[gettext `.po`](https://www.gnu.org/software/gettext/manual/html_node/PO-Files.html) format: `fr.po`, `de.po`,
`es.po`, `it.po`, `pt.po` (Portugal), `pt_BR.po` (Brazil), `ja.po`. Each entry pairs an English text, its `msgid`,
with its translation, its `msgstr`:

```po
msgid "Remove {platform}?"
msgstr "{platform} entfernen?"
```

- Keep every `{placeholder}` as it is: the app replaces it with a name or a number.
- Keep each text on one line: turn off your editor's line wrapping (Poedit wraps by default).
- `msgctxt` tells two uses of the same English apart (`ring` is the consoles' wheel).
- A plural English text has one translation per plural form of the language, as the file's Plural-Forms header
  says.
- Write as people of that language talk to their device, not word for word. When Android has its own name for
  something (a setting, a permission), use that name.

## Fix a translation

Change the `msgstr` in the language's file and open a pull request saying what read wrong. No code changes. The
download notification's three texts are Android's: `strings.xml` of the language's `values-<code>` folder, under
`kotlin/android/src/main/res/`.
`app/test/locale/locale_test.gd` checks every language has every text of `fr.po`, the reference, with the same
placeholders. Japanese is
drawn with the device's own Japanese font, so any character can be used.

## Add a language

1. Copy `app/locale/fr.po` to `app/locale/<code>.po` (the locale code: nl, es_MX…), set its Language and
   Plural-Forms headers, and translate every `msgstr`.
2. List the file in `app/project.godot`, under the internationalization translations.
3. Add the language, named in itself, to `NAMES` in `app/locale/locale.gd`.
4. Add it to `Language` in `kotlin/core/src/main/kotlin/app/cartouche/core/settings/Settings.kt`, its
   `@SerialName` the same code.
5. Translate the texts Android shows itself, the download notification's: copy
   `kotlin/android/src/main/res/values/strings.xml` into a `values-<code>` folder beside `values`, named as Android
   names locales (`values-pt-rBR` for `pt_BR`). No test checks this one.
6. Run the Kotlin tests ([testing.md](testing.md)): `DesktopDemoTest` fails and writes the new
   `kotlin/android/build/desktop.json`; copy it to `app/dev/demo/desktop.json`, the desktop demo's list of languages.
7. Run `GODOT=$GODOT scripts/test_godot.sh res://test/locale`.

A language in a script the app's fonts lack (Korean, Chinese…) also needs the system's face for that script in
`StudioText`, as `_add_japanese()` adds the Japanese one.

## Add a text to the app

Text the user reads goes through `tr()` (or `tr_n()` for a count), sits in a scene's `text`, `title`, `label` or
`note`, or in a settings row's `label` and `note`. Add
its English as a new entry at the end of every `.po` file, translated. For a language you cannot write, put the
English text as its `msgstr` and list those languages in the pull request: someone who reads them will follow. `locale_test.gd` fails on a text a file
lacks.
