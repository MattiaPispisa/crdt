// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

// A long text is wrapped inside its list.
// ignore_for_file: no_adjacent_strings_in_list, lines_longer_than_80_chars

import 'package:greyhound_core/greyhound_core.dart';

/// The page on what the app is, in German.
const AboutText aboutDe = AboutText(
  intro: [
    'Schreib gemeinsam mit anderen an Dokumenten, ohne sie einem Server '
        'anzuvertrauen. Wer mitschreibt, entscheidest du.',
    'Mit Ninja Greyhound erstellst du einen Raum und verschickst die '
        'Einladung, und schon schreiben alle live am selben Dokument. Die '
        'Dokumente gehen direkt von Gerät zu Gerät und liegen nur dort: auf '
        'deinem Gerät und auf den Geräten aller, die dem Raum beigetreten '
        'sind.',
  ],
  sections: [
    AboutSection(
      title: 'Deine Dokumente gehören dir',
      points: [
        '<b>Kein Dokument</b> wird auf einem Server gespeichert',
        '<b>Kein Konto</b> nötig: Namen wählen und losschreiben',
        'Keine Werbung und '
            "<a href='https://mattiapispisa.it/crdt/ninja_greyhound/privacy.html'>kein Tracking</a>",
      ],
    ),
    AboutSection(
      title: 'Gemeinsam schreiben, live',
      points: [
        'Du siehst sofort, was die anderen schreiben und wo sie sich im '
            'Dokument befinden',
        'Alle können <b>gleichzeitig</b> schreiben: Die Änderungen werden '
            'automatisch zusammengeführt',
        'Bis zu <b>8 Personen</b> pro Raum',
      ],
    ),
    AboutSection(
      title: 'Zutritt nur mit Einladung',
      points: [
        'Jeder Raum hat ein <b>Passwort</b>: Die App schlägt eines vor, '
            'oder du wählst dein eigenes',
        'Verschick einen Link: Wer ihn bekommt, kann in der App oder im '
            'Browser beitreten',
      ],
    ),
    AboutSection(
      title: 'Funktioniert auch offline',
      points: [
        'Schreib <b>ohne Verbindung</b> weiter',
        'Deine Änderungen kommen bei den anderen an, sobald ihr wieder '
            'gleichzeitig online seid',
      ],
    ),
    AboutSection(
      title: 'Für Notizen, Listen und Reisepläne',
      points: [
        'Überschriften, Fettschrift, Listen, Tabellen und Bilder',
        'Schaltflächen für die gängigsten Formatierungen und eine '
            'Vorschau des fertigen Dokuments',
        'Versionsverlauf: Sieh dir an, wie das Dokument nach jeder '
            'Änderung aussah',
        'Export als PDF, Webseite oder Textdatei',
        'Helles und dunkles Design',
      ],
    ),
    AboutSection(
      title: 'Gut zu wissen',
      points: [
        'Um Änderungen zu empfangen, müsst ihr gleichzeitig online sein',
        'Ein Server hilft den Geräten, einander zu finden, bekommt die '
            'Dokumente aber nicht',
        'Die Geräte verbinden sich direkt miteinander. Deshalb können die '
            'Personen in einem Raum die IP-Adressen der anderen sehen. Manche '
            'Netzwerke blockieren solche Verbindungen',
        'Wer beitritt, erhält den gesamten Verlauf, <b>auch gelöschten '
            'Text</b>: Lade nur Personen ein, denen du vertraust',
        'Dokumente und Passwörter werden <b>unverschlüsselt</b> auf dem '
            'Gerät gespeichert',
      ],
    ),
  ],
  closing:
      'Die App gibt es auf Deutsch, Englisch, Spanisch, Französisch, '
      'Italienisch und Portugiesisch.',
);
