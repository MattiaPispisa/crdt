// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

// A long text is wrapped inside its list.
// ignore_for_file: no_adjacent_strings_in_list

import 'package:greyhound_core/greyhound_core.dart';

/// The page on what the app is, in Portuguese.
const AboutText aboutPt = AboutText(
  intro: [
    'Escreva documentos Markdown com outras pessoas, em tempo real, direto do '
        'navegador.',
    'O Greyhound Markdown é um editor colaborativo feito com '
        "<a href='https://mattiapispisa.it/crdt/'>crdt_lf</a>: você cria uma "
        'sala, compartilha o ID e todos escrevem no mesmo documento.',
  ],
  sections: [
    AboutSection(
      title: 'Escreva em grupo, ao vivo',
      points: [
        'Veja na hora o que os outros escrevem e em que ponto do documento '
            'eles estão',
        '<b>Não precisa de conta</b>: escolha um nome e comece a escrever',
        'Vocês não precisam estar online ao mesmo tempo: quem se conecta mais '
            'tarde recebe as alterações',
      ],
    ),
    AboutSection(
      title: 'Se a conexão cair',
      points: [
        'O documento também fica salvo no seu navegador',
        'Enquanto a página estiver aberta, você pode <b>continuar '
            'escrevendo</b>: suas alterações serão enviadas quando a conexão '
            'voltar',
      ],
    ),
    AboutSection(
      title: 'Para os seus documentos',
      points: [
        'Uma prévia do documento pronto',
        'Desfazer e refazer, e um histórico para rever versões anteriores',
        'Exportação em .md, .html ou .pdf',
        'Tema claro e escuro',
      ],
    ),
    AboutSection(
      title: 'É bom saber',
      points: [
        'Um servidor <b>guarda uma cópia</b> do documento, sem criptografia, '
            'e a envia para quem entra na sala',
        '<b>Não há senhas</b>: quem tiver o ID da sala pode entrar. '
            'Compartilhe só com pessoas de confiança',
        'Quem entra também recebe o <b>texto apagado</b>',
        'Se um documento tiver muitas alterações, quem entrar mais tarde '
            'talvez não veja as versões mais antigas',
        'O servidor também recebe seu nome, sua cor e a posição do seu '
            'cursor, mas não salva esses dados',
        'Se você excluir uma sala, só a cópia do seu navegador será excluída: '
            'a do servidor <b>será mantida</b>',
      ],
    ),
  ],
  closing:
      'O app está disponível em português, inglês, alemão, espanhol, francês '
      'e italiano.',
);
