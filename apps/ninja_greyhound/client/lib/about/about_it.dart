// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

// A long text is wrapped inside its list.
// ignore_for_file: no_adjacent_strings_in_list, lines_longer_than_80_chars

import 'package:greyhound_core/greyhound_core.dart';

/// The page on what the app is, in Italian.
const AboutText aboutIt = AboutText(
  intro: [
    'Scrivi documenti insieme a chi vuoi, senza affidarli a un server.',
    'Con Ninja Greyhound crei una stanza, mandi l’invito e scrivete tutti '
        'sullo stesso documento, in tempo reale. I documenti passano '
        'direttamente da un dispositivo all’altro e restano solo lì: sul tuo '
        'e su quelli di chi è entrato nella stanza.',
  ],
  sections: [
    AboutSection(
      title: 'I documenti restano vostri',
      points: [
        '<b>Nessun documento</b> viene salvato su un server',
        'Non serve un <b>account</b>: scegli un nome e inizi a scrivere',
        'Niente pubblicità e '
            "<a href='https://mattiapispisa.it/crdt/ninja_greyhound/privacy.html'>nessun tracciamento</a>",
      ],
    ),
    AboutSection(
      title: 'Scrivete insieme, in tempo reale',
      points: [
        'Vedi subito quello che scrivono gli altri, e in che punto si trovano',
        'Potete scrivere tutti <b>nello stesso momento</b>: le modifiche '
            'si uniscono da sole',
        'Fino a <b>8 persone</b> per stanza',
      ],
    ),
    AboutSection(
      title: 'Entra solo chi ha l’invito',
      points: [
        'Ogni stanza ha una <b>password</b>: la propone l’app, oppure la '
            'scegli tu',
        'Mandi un link e chi lo riceve può entrare, dall’app o dal browser',
      ],
    ),
    AboutSection(
      title: 'Funziona anche senza connessione',
      points: [
        'Continui a scrivere <b>offline</b>',
        'Le modifiche arrivano agli altri quando siete di nuovo online insieme',
      ],
    ),
    AboutSection(
      title: 'Per appunti, liste e programmi di viaggio',
      points: [
        'Titoli, grassetto, elenchi, tabelle e immagini',
        'Pulsanti per la formattazione più comune, e un’anteprima del '
            'documento finito',
        'Cronologia: rivedi il documento com’era dopo ogni modifica',
        'Esportazione in PDF, pagina web o file di testo',
        'Tema chiaro e scuro',
      ],
    ),
    AboutSection(
      title: 'Buono a sapersi',
      points: [
        'Per ricevere le modifiche dovete essere online nello stesso momento',
        'Un server aiuta i dispositivi a trovarsi, ma non riceve i documenti',
        'I dispositivi si collegano direttamente, quindi chi è nella '
            'stanza può vedere l’indirizzo IP degli altri. Alcune reti '
            'bloccano questi collegamenti',
        'Chi entra riceve tutta la cronologia, <b>compreso il testo '
            'cancellato</b>: invita solo persone di fiducia',
        'Documenti e password sono salvati sul dispositivo <b>senza '
            'cifratura</b>',
      ],
    ),
  ],
  closing:
      'L’app è in italiano, inglese, tedesco, spagnolo, francese e portoghese.',
);
