import 'dart:async';

import 'package:flutter/widgets.dart';

import 'src/notes.g.dart';

export 'src/notes.g.dart';

/// Takes ownership of [store]. Pass the same handle on rebuilds.
/// Writers can use it while this view is mounted.
class NotesView extends StatefulWidget {
  const NotesView({super.key, required this.store, this.search = ''});

  final NoteStore store;
  final String search;

  @override
  State<NotesView> createState() => _NotesViewState();
}

class _NotesViewState extends State<NotesView> {
  late Stream<List<Note>> _notes = widget.store.watch(search: widget.search);

  @override
  void didUpdateWidget(NotesView oldWidget) {
    super.didUpdateWidget(oldWidget);
    final replaced = !identical(widget.store, oldWidget.store);
    if (replaced || widget.search != oldWidget.search) {
      _notes = widget.store.watch(search: widget.search);
    }
    if (replaced) unawaited(_release(oldWidget.store));
  }

  Future<void> _release(NoteStore store) async {
    try {
      await store.close();
    } finally {
      store.dispose();
    }
  }

  @override
  void dispose() {
    unawaited(_release(widget.store));
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<List<Note>>(
      // Discard the previous results immediately when the search changes.
      key: ObjectKey(_notes),
      stream: _notes,
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return Text('Cannot read notes: ${snapshot.error}');
        }
        final notes = snapshot.data;
        if (notes == null) return const Text('Loading notes…');
        if (notes.isEmpty) return const Text('No notes');
        return ListView.builder(
          itemCount: notes.length,
          itemBuilder: (context, index) {
            final note = notes[index];
            return Text(note.text, key: ValueKey(note.id));
          },
        );
      },
    );
  }
}
