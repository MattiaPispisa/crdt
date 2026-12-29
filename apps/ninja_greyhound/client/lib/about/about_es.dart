// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

// A long text is wrapped inside its list.
// ignore_for_file: no_adjacent_strings_in_list, lines_longer_than_80_chars

import 'package:greyhound_core/greyhound_core.dart';

/// The page on what the app is, in Spanish.
const AboutText aboutEs = AboutText(
  intro: [
    'Escribe documentos con quien quieras, sin dejarlos en manos de un '
        'servidor.',
    'Con Ninja Greyhound creas una sala, envías la invitación y todos '
        'escriben en el mismo documento, en tiempo real. Los documentos pasan '
        'directamente de un dispositivo a otro y se quedan solo ahí: en el '
        'tuyo y en los de quienes han entrado en la sala.',
  ],
  sections: [
    AboutSection(
      title: 'Tus documentos siguen siendo tuyos',
      points: [
        '<b>Ningún documento</b> se guarda en un servidor',
        'No hace falta una <b>cuenta</b>: elige un nombre y empieza a escribir',
        'Sin publicidad y '
            "<a href='https://mattiapispisa.it/crdt/ninja_greyhound/privacy.html'>sin rastreo</a>",
      ],
    ),
    AboutSection(
      title: 'Escribe con otras personas en tiempo real',
      points: [
        'Ves al momento lo que escriben los demás y en qué punto del '
            'documento están',
        'Todos pueden escribir <b>a la vez</b>: los cambios se combinan solos',
        'Hasta <b>8 personas</b> por sala',
      ],
    ),
    AboutSection(
      title: 'Solo se entra con invitación',
      points: [
        'Cada sala tiene una <b>contraseña</b>: la app te propone una, o '
            'la eliges tú',
        'Envía un enlace y quien lo reciba podrá entrar desde la app o '
            'desde un navegador web',
      ],
    ),
    AboutSection(
      title: 'También funciona sin conexión',
      points: [
        'Sigue escribiendo aunque <b>no tengas internet</b>',
        'Los demás reciben tus cambios cuando vuelves a coincidir con '
            'ellos en línea',
      ],
    ),
    AboutSection(
      title: 'Para notas, listas y planes de viaje',
      points: [
        'Títulos, negrita, listas, tablas e imágenes',
        'Botones para los formatos más habituales y una vista previa del '
            'documento terminado',
        'Historial de versiones: mira cómo quedó el documento después de '
            'cada cambio',
        'Exportación a PDF, página web o archivo de texto',
        'Tema claro y oscuro',
      ],
    ),
    AboutSection(
      title: 'Lo que conviene saber',
      points: [
        'Para recibir los cambios, tienes que estar en línea al mismo '
            'tiempo que los demás',
        'Un servidor ayuda a los dispositivos a encontrarse, pero no '
            'recibe los documentos',
        'Los dispositivos se conectan directamente entre sí, así que '
            'quienes están en una sala pueden ver la dirección IP de los '
            'demás. Algunas redes bloquean estas conexiones',
        'Quien entra recibe todo el historial, <b>incluido el texto '
            'borrado</b>: invita solo a personas de confianza',
        'Los documentos y las contraseñas se guardan <b>sin cifrar</b> en '
            'el dispositivo',
      ],
    ),
  ],
  closing:
      'La app está disponible en español, inglés, alemán, francés, '
      'italiano y portugués.',
);
