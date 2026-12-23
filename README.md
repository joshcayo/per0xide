# per0xide

per0xide is a wallpaper editor for iOS 27.0.1, built on Josh's hotd0g fork. It "eats away" at the sandbox and lets you install PosterBoard wallpapers from one app.

It combines:

- **GestaltX's app shell and safe apply flow.** Pack storage, hashed installs, rollback, remove, and restore originals.
- **blobswap's PosterBoard paths.** Descriptor folders, provider discovery, and ID randomization.
- **hotd0g access.** The reversible sandbox grant to the PosterBoard container.
- **Cowabunga + CAPlayground feeds.** Explore shows both wallpaper lists together.
- **Flake's iOS 27 Clownfish fix.** Renames wallpaper content so iOS 27 can load it.

## Features

- **Wallpapers tab**: import `.tendies` or `.zip` packs, see wallpaper cards with previews, apply, uninstall, delete, and restore originals.
- **Live apply log**: when you press Apply, a log window shows the wallpaper name, provider, target paths, hash checks, wallpaper ID, and the final result.
- **Explore tab**: browse and search Cowabunga and CAPlayground wallpapers together. Both sources are fetched, with a filter for either one.
- **Settings tab**: access status, access check, recent logs, restore originals, open PosterBoard, and credits.

## Build

GitHub Actions builds an unsigned IPA on every push to `main`.

1. Push the repo to GitHub.
2. Open **Actions** and run **build ipa**.
3. Download the **per0xide-ipa** artifact.

The app target is still named `hotd0g` in Xcode. The display name is `per0xide`.

## How apply works

1. per0xide asks hotd0g for access to `/private/var/mobile/Containers/Data/Application`.
2. It finds the PosterBoard container under `Library/Application Support/PRBPosterExtensionDataStore`.
3. It copies the wallpaper descriptor into the provider's `descriptors` folder under a new UUID.
4. It hashes every file before and after the copy and verifies the result.
5. It saves the original PosterBoard defaults once, then sets `PBF_RESET_FILE_PROTECTIONS` to true.
6. It opens PosterBoard. Pick the wallpaper from Wallpaper Gallery.

If a step fails, per0xide removes the folders it created in that run. Installed folders are only removed when their hashes still match; changes made outside per0xide are left alone.

## Notes

- Use only on your own device.
- iOS 27 support uses Flake's Clownfish rename. If a wallpaper does not appear, run **Restore Original Wallpapers**, then apply it again.
- Community wallpapers come from the Cowabunga (SerStars/Nugget-Wallpapers) and CAPlayground feeds. Credit goes to their creators.
- per0xide is licensed under GPL-3.0. See [LICENSE](LICENSE) and [CREDITS.md](CREDITS.md).
