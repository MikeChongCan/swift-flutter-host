# PhotosUI and Photos

`import PhotosUI` and `import Photos` off Apple platforms: the picker for photos and videos, not the library behind it. The code is in
`SwiftUIPhotosUI`, which also builds on a Mac and is tested there. `import SwiftUI` does not give them, as on iOS. `canImport(PhotosUI)` and
`canImport(Photos)` are true on Android, Linux and Windows for every package in the build.

`PhotosPicker(selection:matching:preferredItemEncoding:label:)` and `.photosPicker(isPresented:selection:matching:preferredItemEncoding:)`, for one
item. The filter knows `.images`, `.videos` and `.any(of:)`; without one both are shown.

| | What opens |
|---|---|
| Flutter backend, Android | Android's photo picker, without any permission. Before Android 11, and where the system has none, its picker for documents |
| Flutter backend, Windows | The file dialog, for the usual kinds of pictures and films |
| The engine's other backends | Their file dialog |
| Flutter backend elsewhere | Nothing; reported |

**`PhotosPickerItem`:** nothing is read before `loadTransferable(type:)`. On Android it copies the file to the cache folder on another thread, gives it to
the type, and deletes the copy when the type's closure has returned, as on iOS. On Windows the type gets the user's own file: it must not delete
it. The result is nil if the type takes none of `supportedContentTypes`.

**Different from Apple's:**
- Each choice is a new item, so the same photo picked twice is a change. There is no `itemIdentifier`.
- Nothing is converted: `preferredItemEncoding` `.automatic` and `.current` both give the file as it is, also a HEIC one.
- An item can be read while the app runs, not after a new start.
- `isPresented = false` does not close an open picker.
- `PHPhotoLibrary.authorizationStatus(for:)` is always `.notDetermined`: nobody has asked the user, and the picker needs no answer.

Not there, so code that uses it does not compile: `loadTransferable(type: Image.self)` (take `Data`), several items at once, `itemIdentifier`, the other filters, `.compatible`, `PHPickerViewController`,
and all that reads the library.
