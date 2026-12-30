# PhotosUI and Photos

`import PhotosUI` and `import Photos` off Apple platforms: the picker for photos and videos, not the library behind it. The code is in
`SwiftUIPhotosUI`, which also builds on a Mac and is tested there. `import SwiftUI` does not give them, as on iOS. `canImport(PhotosUI)` and
`canImport(Photos)` are true on Android, Linux and Windows for every package in the build.

`PhotosPicker` and `.photosPicker(...)` accept a binding to one item or an array. For an array, set `maxSelectionCount` to a positive value or pass `nil` to use the system maximum. The filter knows `.images`, `.videos` and `.any(of:)`. With no filter, the picker shows both.

| | What opens |
|---|---|
| Flutter backend, Android | Android's photo picker, with single and multiple selection and temporary read access to chosen items. The system document picker is the fallback. |
| Flutter backend, Windows | Single selection using the file dialog for common image and video types. Multiple selection reports a diagnostic. |
| The engine's other backends | Their file dialog |
| Flutter backend elsewhere | Nothing; reported |

**`PhotosPickerItem`:** nothing is read before `loadTransferable(type:)`. On Android it copies the file to the cache folder on another thread, gives it to
the type, and deletes the copy when the type's closure has returned, as on iOS. On Windows the type gets the user's own file: it must not delete
it. The result is nil if the type takes none of `supportedContentTypes`.

**Selection and loading**

- Cancel preserves the bound selection. A new picker does not mark the previous items.
- `.ordered` uses tap order on Android 15+ or SDK extension R 12+. Older releases and document providers can return a different order and report this limit. Continuous selection is unavailable.
- Each choice is a new item, so the same photo picked twice is a change. There is no `itemIdentifier`.
- `preferredItemEncoding` `.automatic` and `.current` use the original file. On Android, `.compatible` converts HEIC, HEIF and AVIF images to JPEG.
- Read the item during the Android URI grant. Copy it to app storage to keep it after the app stops or the device restarts.
- `isPresented = false` does not close an open picker.
- `PHPhotoLibrary.authorizationStatus(for:)` reports `.restricted` with a diagnostic because this module has no direct library access. `PhotosPicker` uses the system's grant for each selected item.

Asset identifiers, other filters, `PHPickerViewController`, and direct library access are unavailable.
