// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

// A long text is wrapped inside its list.
// ignore_for_file: no_adjacent_strings_in_list, lines_longer_than_80_chars

import 'package:greyhound_core/greyhound_core.dart';

/// The page on what the app is, in English.
const AboutText aboutEn = AboutText(
  intro: [
    'Write documents with the people you choose, without handing them to '
        'a server.',
    'With Ninja Greyhound you create a room, send the invite, and '
        'everyone writes in the same document, live. Documents go straight '
        'from one device to another and stay only there: on yours, and on '
        'those of the people who joined the room.',
  ],
  sections: [
    AboutSection(
      title: 'Your documents stay yours',
      points: [
        '<b>No document</b> is stored on a server',
        '<b>No account</b>: pick a name and start writing',
        'No advertising and '
            "<a href='https://mattiapispisa.it/crdt/ninja_greyhound/privacy.html'>no tracking</a>",
      ],
    ),
    AboutSection(
      title: 'Write together, live',
      points: [
        'See right away what the others write, and where they are in the '
            'document',
        'Everyone can write <b>at the same time</b>: the changes merge on '
            'their own',
        'Up to <b>8 people</b> in a room',
      ],
    ),
    AboutSection(
      title: 'Only people with the invite get in',
      points: [
        'Every room has a <b>password</b>: the app proposes one, or you '
            'choose your own',
        'Send a link, and whoever receives it can join from the app or a '
            'web browser',
      ],
    ),
    AboutSection(
      title: 'It works offline too',
      points: [
        'Keep writing <b>without a connection</b>',
        'Your changes reach the others when you are online together again',
      ],
    ),
    AboutSection(
      title: 'For notes, lists and travel plans',
      points: [
        'Headings, bold text, lists, tables and images',
        'Buttons for the most common formatting, and a preview of the '
            'finished document',
        'Version history: see the document as it was after each change',
        'Export as a PDF, a web page or a text file',
        'Light and dark theme',
      ],
    ),
    AboutSection(
      title: 'Good to know',
      points: [
        'To receive changes, you need to be online at the same time',
        'A server helps the devices find each other, but it does not '
            'receive the documents',
        'The devices connect directly, so the people in a room can see '
            'each other’s IP address. Some networks block these connections',
        'Whoever joins receives the whole history, <b>deleted text '
            'included</b>: invite only people you trust',
        'Documents and passwords are saved on the device <b>without '
            'encryption</b>',
      ],
    ),
  ],
  closing:
      'The app is in English, German, Spanish, French, Italian and Portuguese.',
);
