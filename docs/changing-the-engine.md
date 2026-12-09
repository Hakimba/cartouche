# Changing the engine

Cartouche's APK is exported with Godot 4.7.2 and a few changes of its own: one patch per change in
`tools/godot/patches/`, applied in order by `scripts/godot_template.sh`
([the engine template](README.md#the-engine-template)). The patches live in this repository, so one pull request
holds an engine change and the app code that uses it.

A patch is never edited by hand. `scripts/godot_template.sh source` turns the patches into a checkout of the
engine with one commit each, and `scripts/godot_template.sh export` turns its commits back into the patches.

Only the Android export uses the patched engine. The editor, the tests and the desktop app run on the official
Godot, and an export falls back to the official template when Cartouche's is not built: the app must work the
same on both. An engine change is something the official engine ignores, such as a project setting, never
something the app cannot run without.

## The steps

1. **Check the engine out.**

   ```sh
   scripts/godot_template.sh source      # prints the checkout's path: ~/.cache/cartouche/godot/source
   ```

   It is Godot at its tag, on the branch `cartouche`, with one commit per patch.

2. **Change it and commit**, as in any git repository. A new change is a new commit; a correction of an existing
   patch goes into that patch's commit (`git commit --fixup`, `git rebase -i --autosquash`). The
   [message](#the-commit-message) is the patch's description.

3. **Write the patches back.**

   ```sh
   scripts/godot_template.sh export      # rewrites tools/godot/patches/ from the commits
   ```

4. **Build the template and try it on a device.**

   ```sh
   scripts/godot_template.sh build       # about an hour the first time; later builds reuse what is compiled
   scripts/build.sh --install            # the export prints which template it used
   ```

   `build` needs `scons`, JDK 17 and the NDK the script names.

5. **Open one pull request** on Cartouche with the patches and the app's code. Say which device you tried it on.

`source` and `build` reset the checkout to what the patches say. They stop instead when it holds uncommitted
changes, or commits `export` has not written yet: nothing is lost by running them.

## The commit message

The subject follows Godot's own: the area, a colon, what changes. The body says why Cartouche needs the change.
Its last line says where the change stands in Godot, one of:

```
Upstream: not proposed.
Upstream: proposed, godotengine/godot#N.
Upstream: merged, godotengine/godot COMMIT.
```

A patch Godot merged goes when the engine version holds it.

Propose to Godot whatever is useful outside Cartouche: every change Godot takes is one patch fewer to carry. A
proposal is a branch of your own fork of Godot, from its `master`, holding the commit (`git cherry-pick`), and a
pull request there. Rewording a message changes no build: the template's fingerprint counts only the lines a
patch changes.

## A new engine version

1. In `scripts/godot_template.sh`, set `GODOT_TAG`, `GODOT_COMMIT` and `NDK_VERSION` to the new version's.
2. Move the commits onto it, solving what conflicts, and drop the patches the new version holds:

   ```sh
   cd ~/.cache/cartouche/godot/source
   git fetch --depth 1 origin tag NEW_TAG
   git rebase --onto NEW_TAG OLD_TAG
   ```

3. `scripts/godot_template.sh export`, then `build`.

The editor and the export templates named in [CONTRIBUTING.md](../CONTRIBUTING.md#build-and-check) change with it.
