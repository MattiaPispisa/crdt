// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

// A long text is wrapped inside its list.
// ignore_for_file: no_adjacent_strings_in_list

import 'package:greyhound_core/greyhound_core.dart';

/// The page on what the app is, in Italian.
const AboutText aboutIt = AboutText(
  intro: [
    'Scrivi documenti Markdown insieme ad altre persone, in tempo reale, '
        'dal browser.',
    'Greyhound Markdown è un editor collaborativo basato su '
        "<a href='https://mattiapispisa.it/crdt/'>crdt_lf</a>: crei una "
        'stanza, ne condividi l’ID e scrivete tutti sullo stesso documento.',
  ],
  sections: [
    AboutSection(
      title: 'Scrivete insieme, in tempo reale',
      points: [
        'Vedi subito quello che scrivono gli altri, e in che punto del '
            'documento si trovano',
        '<b>Niente account</b>: scegli un nome e inizi a scrivere',
        'Non serve essere online nello stesso momento: chi si collega più '
            'tardi trova le modifiche',
      ],
    ),
    AboutSection(
      title: 'Se cade la connessione',
      points: [
        'Il documento viene salvato anche nel tuo browser',
        'Finché la pagina è aperta, puoi <b>continuare a scrivere</b>: le '
            'modifiche vengono inviate appena torna la connessione',
      ],
    ),
    AboutSection(
      title: 'Per i tuoi documenti',
      points: [
        'Un’anteprima del documento finito',
        'Puoi annullare e ripristinare le modifiche, e rivedere le '
            'versioni precedenti',
        'Esportazione in .md, .html o .pdf',
        'Tema chiaro e scuro',
      ],
    ),
    AboutSection(
      title: 'Buono a sapersi',
      points: [
        'Un server <b>conserva una copia</b> del documento, senza '
            'cifratura, e la manda a chi entra nella stanza',
        '<b>Non ci sono password</b>: chi ha l’ID della stanza può entrare. '
            'Condividilo solo con persone di fiducia',
        'Chi entra riceve anche il <b>testo cancellato</b>',
        'Se un documento ha molte modifiche, chi entra più tardi potrebbe '
            'non vedere le versioni più vecchie',
        'Il server riceve anche il tuo nome, il tuo colore e la posizione '
            'del cursore, ma non li salva',
        'Se elimini una stanza, elimini solo la copia nel tuo browser: '
            'quella sul server <b>resta</b>',
      ],
    ),
  ],
  closing:
      'L’app è in italiano, inglese, tedesco, spagnolo, francese e '
      'portoghese.',
);
