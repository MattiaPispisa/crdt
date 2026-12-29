// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

// A long text is wrapped inside its list.
// ignore_for_file: no_adjacent_strings_in_list

import 'package:greyhound_core/greyhound_core.dart';

/// The page on what the app is, in French.
const AboutText aboutFr = AboutText(
  intro: [
    'Écrivez des documents Markdown à plusieurs, en temps réel, depuis votre '
        'navigateur.',
    'Greyhound Markdown est un éditeur collaboratif basé sur '
        "<a href='https://mattiapispisa.it/crdt/'>crdt_lf</a> : vous créez un "
        'salon, vous partagez son ID et tout le monde écrit dans le même '
        'document.',
  ],
  sections: [
    AboutSection(
      title: 'Écrivez ensemble, en direct',
      points: [
        'Vous voyez aussitôt ce que les autres écrivent et où ils se trouvent '
            'dans le document',
        '<b>Pas de compte</b> : choisissez un nom et commencez à écrire',
        'Pas besoin d’être en ligne en même temps : ceux qui se connectent '
            'plus tard reçoivent les modifications',
      ],
    ),
    AboutSection(
      title: 'En cas de coupure de connexion',
      points: [
        'Le document est aussi enregistré dans votre navigateur',
        'Tant que la page est ouverte, vous pouvez <b>continuer à '
            'écrire</b> : vos modifications sont envoyées dès que la '
            'connexion revient',
      ],
    ),
    AboutSection(
      title: 'Pour vos documents',
      points: [
        'Un aperçu du document final',
        'Vous pouvez annuler et rétablir vos modifications, et revoir les '
            'versions précédentes',
        'Export en .md, .html ou .pdf',
        'Thème clair et thème sombre',
      ],
    ),
    AboutSection(
      title: 'Bon à savoir',
      points: [
        'Un serveur <b>conserve une copie</b> du document, sans chiffrement, '
            'et l’envoie à toute personne qui rejoint le salon',
        '<b>Pas de mot de passe</b> : toute personne qui a l’ID du salon peut '
            'entrer. Ne le partagez qu’avec des personnes de confiance',
        'Toute personne qui entre reçoit aussi le <b>texte supprimé</b>',
        'Si un document compte beaucoup de modifications, les personnes qui '
            'arrivent plus tard ne verront peut-être pas les versions les '
            'plus anciennes',
        'Le serveur reçoit aussi votre nom, votre couleur et la position de '
            'votre curseur, mais ne les enregistre pas',
        'Si vous supprimez un salon, seule la copie de votre navigateur est '
            'supprimée : celle du serveur <b>est conservée</b>',
      ],
    ),
  ],
  closing:
      'L’app est disponible en français, anglais, allemand, espagnol, italien '
      'et portugais.',
);
