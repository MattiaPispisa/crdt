// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

// A long text is wrapped inside its list.
// ignore_for_file: no_adjacent_strings_in_list

import 'package:greyhound_core/greyhound_core.dart';

/// The page on what the app is, in English.
const AboutText aboutEn = AboutText(
  intro: [
    'Write Markdown documents with other people, live, in your web browser.',
    'Greyhound Markdown is a collaborative editor built on '
        "<a href='https://mattiapispisa.it/crdt/'>crdt_lf</a>: you create a "
        'room, share its ID, and everyone writes in the same document.',
  ],
  sections: [
    AboutSection(
      title: 'Write together, live',
      points: [
        'See right away what the others write, and where they are in the '
            'document',
        '<b>No account</b>: pick a name and start writing',
        'You don’t have to be online at the same time: whoever connects '
            'later gets the changes',
      ],
    ),
    AboutSection(
      title: 'If the connection drops',
      points: [
        'The document is also saved in your browser',
        'As long as the page is open, you can <b>keep writing</b>: your '
            'changes are sent when the connection comes back',
      ],
    ),
    AboutSection(
      title: 'For your documents',
      points: [
        'A preview of the finished document',
        'Undo and redo, and a history to look back at earlier versions',
        'Export as .md, .html or .pdf',
        'Light and dark theme',
      ],
    ),
    AboutSection(
      title: 'Good to know',
      points: [
        'A server <b>keeps a copy</b> of the document, without '
            'encryption, and sends it to whoever joins the room',
        'There are <b>no passwords</b>: anyone who has the room ID can join. '
            'Share it only with people you trust',
        'Whoever joins also receives the <b>deleted text</b>',
        'If a document has many changes, people who join later may not see '
            'its oldest versions',
        'The server also receives your name, your color and the position of '
            'your cursor, but does not save them',
        'Deleting a room only removes the copy in your browser: the one '
            'on the server <b>stays there</b>',
      ],
    ),
  ],
  closing:
      'The app is in English, German, Spanish, French, Italian and '
      'Portuguese.',
);
