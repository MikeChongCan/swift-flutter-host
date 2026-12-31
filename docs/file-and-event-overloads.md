# File dialogs and external events

`fileExporter` accepts a file document, a collection of file documents, a transferable item or a collection of transferable items. The single-item variants ask for a file, while collection variants ask for a folder. Transferable exports use the registered type representations. Android's document picker uses a `content://` destination, so the host copies staged files through the document provider and returns the provider's URLs. Completion receives the selected destination or a write error. Cancelling calls `onCancellation` and clears the presentation binding.

The collection exporter finishes rendering every file document in a private folder before it publishes any of them. A file that appears in the selected local folder while the app renders the documents causes a collision error. If rendering fails, the exporter leaves the destination alone. Publishing separate files can still stop part way through if the process ends.

On non-Apple platforms `FileWrapper` keeps both children when two additions request the same name. Use the key returned by `addFileWrapper` to look up each child. `matchesContents(of:)` checks directory entries recursively, compares the target of a symbolic link, and uses modification dates and permissions for regular files.

On Linux and Android, `FileWrapper(url:options:)` and `read(from:options:)` throw `CocoaError.fileReadNoSuchFile` when the file or its parent directory is missing. The error names the requested file. A failed reload leaves the previous contents intact.

An atomic `FileWrapper` write builds and syncs a complete package beside the destination. On Linux and on Android 11 (API 30) or later, the writer exchanges directories in one operation when the filesystem supports it. Android 9 and 10 (API 28 and 29) use the recovery procedure below. The minimum Android API is 28. A missing exchange function or a filesystem that rejects exchange also selects this procedure.

1. Move the previous package to a hidden backup under `.swiftui-packages-v1` in the same parent.
2. Move the complete new package into place and sync the directories before removing the backup.
3. If the writer stops between moves, the next `FileWrapper` read, comparison or write restores the original. If the second move finished, it keeps the replacement and removes the backup. If another program filled the empty destination, the operation reports a conflict and keeps both copies.

Linux and Android lock the parent directory across processes. A parent may allow access to a known name but deny a directory listing. In that case, or when the filesystem refuses the directory lock, the host tries a record lock in the app's temporary directory. Processes must share that directory for this fallback to coordinate them. If neither lock is available, the host logs the restriction and coordinates only within the process. Programs that bypass `FileWrapper` can see the gap between the two moves.

An atomic save still works if the parent cannot be opened for sync because it only grants write and search access. A filesystem that rejects directory sync with `EINVAL` or `ENOTSUP` also permits a save. In these cases a power loss can roll back directory changes. Regular files must always sync successfully. Other directory sync errors still fail the save.

The portable Windows path uses the same recovery sequence with a process-local lock and file sync only. Apple platforms use Foundation's own implementation. The crash tests cover process death. They do not simulate power loss.

The `WritableDocument` overloads capture the document's snapshot, give a writer a private file URL and publish the finished output to the selected location. `FileWrapperDocumentWriter` handles file wrappers. On Apple platforms these overloads require SDK 27 or later for Foundation’s `Subprogress` and `ProgressManager`. The existing `FileDocument` exporters remain available with SDK 26. Android and other non-Apple targets use Foundation’s `Progress`. This support covers explicit exports. The existing `DocumentGroup` still uses the `FileDocument` and `ReferenceFileDocument` opening and autosave model.

`fileMover` accepts a local file or a collection of local files. It asks for the destination folder, checks for collisions and moves the files. It tries to restore earlier moves if a later move fails.

`SystemFiles` and `FileDialogs.present` use the most recently created window that is still open. Closing that window returns `nil` to its waiting file dialog callers. A late choice cannot complete a dialog in another window.

On Android, closing the app window cancels its open picker and any undelivered imports. Closing just the picker releases the presentation binding while the host [copies the selection](system-services.md#android-documents). A later completion belongs to the original request and cannot dismiss a new picker. Once a provider write starts, the host keeps its staged files until the worker returns the result. A new window can open a picker while the previous export finishes.

The host reads from the staged file before it opens an existing document for replacement. A missing file or a directory leaves the document intact. An empty file is a valid export. If the process stops or a write fails after the output opens, the provider can leave a partial document.

For an Android document-provider destination, the bridge accepts ordinary files in the app's home or temporary directory. The provider must create each file under its original name and return bytes matching the staged copy. The bridge checks the source identities and contents again before removing them. If the picker is cancelled, the provider returns an error, a name collides or a source changes, the local files are kept. A provider can leave new files behind after a partial write. Provider-to-provider moves, directories and symbolic links report as unsupported.

If a later rename or the last verification fails, the bridge restores each original with an exclusive copy. It deletes the backup only after checking the bytes. If a path is now occupied or the copy fails, the move reports an error and the backup stays in a hidden `.swiftui-move-…` folder beside the source. The new file is never overwritten. Gate 0's `cold=move-undo` checks a missing source and a new file at an original path. Expect `GATE move-undo DONE 2/2`.

`navigationDocument(_:preview:)` places the preview title and share action in the phone navigation bar's title menu. An `Image` can supply the menu icon. A URL also sets the represented document where the host provides a window proxy. Custom artwork in the system share sheet still reports as unsupported. Host-specific share limits apply to the transferable content.

`onOpenURL(prefersInApp:)` changes the browser preference for the view's `openURL` environment action. Android uses its Custom Tabs service for web links. If the host cannot open a tab, the view reports that and opens the system browser. Custom actions can still handle, discard or redirect the link. The incoming `onOpenURL(perform:)` handler continues to receive links from the host.

`userActivity(_:element:_:)` updates the activity when a value appears or changes and resigns it when the value becomes `nil`. Handoff and Spotlight depend on event delivery from the platform. The Flutter host reports that it lacks these events.

`handlesExternalEvents(preferring:allowing:)` combines the event conditions supplied by the views in each window. A host with multiple windows routes an external event to a preferred open window first, then to an allowing window. If neither matches and the host can open a scene, `handlesExternalEvents(matching:)` selects the matching scene, or the first eligible scene without conditions. Conditions match case-insensitive and diacritic-insensitive substrings. `*` matches any event. Flutter's single-window host delivers events to the open scene.

`allowsWindowActivationEvents()` opts into inactive-window clicks on the AppKit host. A disabled setting takes precedence for the whole window. The Flutter host reports that it cannot provide click-through.
