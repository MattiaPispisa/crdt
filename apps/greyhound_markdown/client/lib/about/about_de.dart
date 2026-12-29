// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

// A long text is wrapped inside its list.
// ignore_for_file: no_adjacent_strings_in_list

import 'package:greyhound_core/greyhound_core.dart';

/// The page on what the app is, in German.
const AboutText aboutDe = AboutText(
  intro: [
    'Schreib gemeinsam mit anderen an Markdown-Dokumenten, live und direkt im '
        'Browser.',
    'Greyhound Markdown ist ein Editor für die Zusammenarbeit, auf Basis von '
        "<a href='https://mattiapispisa.it/crdt/'>crdt_lf</a>: Du erstellst "
        'einen Raum, teilst die Raum-ID, und alle schreiben am selben '
        'Dokument.',
  ],
  sections: [
    AboutSection(
      title: 'Gemeinsam schreiben, live',
      points: [
        'Du siehst sofort, was die anderen schreiben und wo sie sich im '
            'Dokument befinden',
        '<b>Kein Konto</b> nötig: Namen wählen und losschreiben',
        'Ihr müsst nicht gleichzeitig online sein: Wer später dazukommt, '
            'bekommt die Änderungen trotzdem',
      ],
    ),
    AboutSection(
      title: 'Wenn die Verbindung abbricht',
      points: [
        'Das Dokument wird auch in deinem Browser gespeichert',
        'Solange die Seite geöffnet ist, kannst du <b>weiterschreiben</b>: '
            'Deine Änderungen werden gesendet, sobald die Verbindung wieder '
            'da ist',
      ],
    ),
    AboutSection(
      title: 'Für deine Dokumente',
      points: [
        'Eine Vorschau des fertigen Dokuments',
        'Änderungen rückgängig machen und wiederholen, und im Versionsverlauf '
            'frühere Versionen ansehen',
        'Export als .md, .html oder .pdf',
        'Helles und dunkles Design',
      ],
    ),
    AboutSection(
      title: 'Gut zu wissen',
      points: [
        'Ein Server <b>speichert eine unverschlüsselte Kopie</b> des '
            'Dokuments und schickt sie allen, die dem Raum beitreten',
        'Es gibt <b>keine Passwörter</b>: Wer die Raum-ID hat, kann '
            'beitreten. Teile sie nur mit Personen, denen du vertraust',
        'Wer beitritt, bekommt auch den <b>gelöschten Text</b>',
        'Wenn ein Dokument viele Änderungen hat, sind die ältesten Versionen '
            'für alle, die später beitreten, möglicherweise nicht mehr zu '
            'sehen',
        'Der Server bekommt auch deinen Namen, deine Farbe und die Position '
            'deines Cursors, speichert sie aber nicht',
        'Wenn du einen Raum löschst, wird nur die Kopie in deinem Browser '
            'gelöscht: Die auf dem Server <b>bleibt erhalten</b>',
      ],
    ),
  ],
  closing:
      'Die App gibt es auf Deutsch, Englisch, Spanisch, Französisch, '
      'Italienisch und Portugiesisch.',
);
