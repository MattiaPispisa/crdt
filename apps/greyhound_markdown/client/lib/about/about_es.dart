// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

// A long text is wrapped inside its list.
// ignore_for_file: no_adjacent_strings_in_list

import 'package:greyhound_core/greyhound_core.dart';

/// The page on what the app is, in Spanish.
const AboutText aboutEs = AboutText(
  intro: [
    'Escribe documentos Markdown con otras personas, en tiempo real y desde '
        'el navegador.',
    'Greyhound Markdown es un editor colaborativo creado con '
        "<a href='https://mattiapispisa.it/crdt/'>crdt_lf</a>: creas una "
        'sala, compartes su ID y todos escriben en el mismo documento.',
  ],
  sections: [
    AboutSection(
      title: 'Escribe con otras personas en tiempo real',
      points: [
        'Ves al momento lo que escriben los demás y en qué punto del '
            'documento están',
        '<b>No hace falta una cuenta</b>: elige un nombre y empieza a escribir',
        'No hace falta coincidir en línea: quien se conecta más tarde recibe '
            'los cambios',
      ],
    ),
    AboutSection(
      title: 'Si se corta la conexión',
      points: [
        'El documento también se guarda en tu navegador',
        'Mientras la página esté abierta, puedes <b>seguir escribiendo</b>: '
            'tus cambios se envían cuando vuelve la conexión',
      ],
    ),
    AboutSection(
      title: 'Para tus documentos',
      points: [
        'Una vista previa del documento terminado',
        'Deshacer y rehacer, y un historial para consultar versiones '
            'anteriores',
        'Exportación a .md, .html o .pdf',
        'Tema claro y oscuro',
      ],
    ),
    AboutSection(
      title: 'Lo que conviene saber',
      points: [
        'Un servidor <b>guarda una copia</b> del documento, sin cifrar, y la '
            'envía a quien entra en la sala',
        '<b>No hay contraseñas</b>: cualquiera que tenga el ID de la sala '
            'puede entrar. Compártelo solo con personas de confianza',
        'Quien entra recibe también el <b>texto borrado</b>',
        'Si un documento tiene muchos cambios, es posible que quienes entren '
            'más tarde no vean las versiones más antiguas',
        'El servidor también recibe tu nombre, tu color y la posición de tu '
            'cursor, pero no los guarda',
        'Si eliminas una sala, solo se elimina la copia de tu navegador: la '
            'del servidor <b>se conserva</b>',
      ],
    ),
  ],
  closing:
      'La app está disponible en español, inglés, alemán, francés, italiano y '
      'portugués.',
);
