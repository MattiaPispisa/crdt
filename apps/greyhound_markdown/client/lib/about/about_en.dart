// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

// A long text is wrapped inside its list.
// ignore_for_file: no_adjacent_strings_in_list

import 'package:greyhound_core/greyhound_core.dart';

/// The page on what the app is, in English.
const AboutText aboutEn = AboutText(
  intro: [
    'Write Markdown documents together, live, in your web browser.',
    'With Greyhound Markdown you create a room and share its ID. Everyone who '
        'joins edits the same document.',
  ],
  sections: [
    AboutSection(
      title: 'Write together, live',
      points: [
        'See what the others write, and where they are in the document',
        '<b>No account</b>: pick a name and start writing',
        'No need to be online at the same time to get the changes',
        'The document also stays in your browser: keep writing '
            '<b>without a connection</b>',
      ],
    ),
    AboutSection(
      title: 'For your documents',
      points: [
        'A preview of the finished document',
        'Undo, redo and version history',
        'Export as <b>.md</b>, .html or .pdf',
        'Light and dark theme',
      ],
    ),
    AboutSection(
      title: 'Good to know',
      points: [
        'A relay server <b>keeps a copy</b> of each document, and sends it to '
            'whoever joins',
        'There are <b>no passwords</b>: anyone who has the room ID can join',
        'The server also receives your name, color and cursor position, and '
            'does not save them',
        'Whoever joins also receives the <b>deleted text</b>',
        'Those who join later may see only the recent version history',
        'Deleting a room removes only the copy on your device',
      ],
    ),
  ],
  closing:
      'The app is in English, German, Spanish, French, Italian and '
      'Portuguese.',
);
