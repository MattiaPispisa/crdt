// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

// A long text is wrapped inside its list.
// ignore_for_file: no_adjacent_strings_in_list, lines_longer_than_80_chars

import 'package:greyhound_core/greyhound_core.dart';

/// The page on what the app is, in French.
const AboutText aboutFr = AboutText(
  intro: [
    'Écrivez vos documents avec qui vous voulez, sans les confier à un '
        'serveur.',
    'Avec Ninja Greyhound, vous créez un salon, vous envoyez l’invitation '
        'et tout le monde écrit dans le même document, en temps réel. Les '
        'documents passent directement d’un appareil à l’autre et ne sont '
        'conservés que sur votre appareil et sur ceux des personnes qui ont '
        'rejoint le salon.',
  ],
  sections: [
    AboutSection(
      title: 'Vos documents restent à vous',
      points: [
        '<b>Aucun document</b> n’est enregistré sur un serveur',
        '<b>Pas de compte</b> : choisissez un nom et commencez à écrire',
        'Ni publicité '
            "<a href='https://mattiapispisa.it/crdt/ninja_greyhound/privacy.html'>ni pistage</a>",
      ],
    ),
    AboutSection(
      title: 'Écrivez ensemble, en direct',
      points: [
        'Vous voyez aussitôt ce que les autres écrivent et où ils se '
            'trouvent dans le document',
        'Tout le monde peut écrire <b>en même temps</b> : les '
            'modifications fusionnent toutes seules',
        'Jusqu’à <b>8 personnes</b> par salon',
      ],
    ),
    AboutSection(
      title: 'Sur invitation uniquement',
      points: [
        'Chaque salon a un <b>mot de passe</b> : l’app vous en propose '
            'un, ou vous choisissez le vôtre',
        'Envoyez un lien : la personne qui le reçoit peut rejoindre le '
            'salon depuis l’app ou un navigateur web',
      ],
    ),
    AboutSection(
      title: 'Fonctionne aussi hors ligne',
      points: [
        'Continuez à écrire <b>sans connexion</b>',
        'Les autres reçoivent vos modifications dès que vous êtes de '
            'nouveau en ligne en même temps qu’eux',
      ],
    ),
    AboutSection(
      title: 'Pour vos notes, vos listes et vos projets de voyage',
      points: [
        'Titres, gras, listes, tableaux et images',
        'Des boutons pour les mises en forme les plus courantes et un '
            'aperçu du document final',
        'Historique des versions : revoyez le document tel qu’il était '
            'après chaque modification',
        'Export en PDF, en page web ou en fichier texte',
        'Thème clair et thème sombre',
      ],
    ),
    AboutSection(
      title: 'Bon à savoir',
      points: [
        'Pour recevoir les modifications, vous devez être en ligne en '
            'même temps que les autres',
        'Un serveur aide les appareils à se trouver, mais il ne reçoit '
            'pas les documents',
        'Les appareils se connectent directement entre eux : les '
            'personnes présentes dans un salon peuvent donc voir l’adresse IP '
            'des autres. Certains réseaux bloquent ces connexions',
        'Toute personne qui entre reçoit l’historique complet, <b>y '
            'compris le texte supprimé</b> : n’invitez que des personnes de '
            'confiance',
        'Les documents et les mots de passe sont enregistrés sur '
            'l’appareil <b>sans chiffrement</b>',
      ],
    ),
  ],
  closing:
      'L’app est disponible en français, anglais, allemand, espagnol, '
      'italien et portugais.',
);
