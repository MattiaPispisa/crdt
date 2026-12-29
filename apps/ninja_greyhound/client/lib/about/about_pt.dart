// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

// A long text is wrapped inside its list.
// ignore_for_file: no_adjacent_strings_in_list, lines_longer_than_80_chars

import 'package:greyhound_core/greyhound_core.dart';

/// The page on what the app is, in Portuguese.
const AboutText aboutPt = AboutText(
  intro: [
    'Escreva documentos com quem você quiser, sem entregá-los a um servidor.',
    'Com o Ninja Greyhound, você cria uma sala, envia o convite e todos '
        'escrevem no mesmo documento, em tempo real. Os documentos vão direto '
        'de um dispositivo para outro e ficam só neles: no seu e nos de quem '
        'entrou na sala.',
  ],
  sections: [
    AboutSection(
      title: 'Seus documentos continuam sendo seus',
      points: [
        '<b>Nenhum documento</b> fica salvo em um servidor',
        'Não precisa de <b>conta</b>: escolha um nome e comece a escrever',
        'Sem anúncios e '
            "<a href='https://mattiapispisa.it/crdt/ninja_greyhound/privacy.html'>sem rastreamento</a>",
      ],
    ),
    AboutSection(
      title: 'Escreva em grupo, ao vivo',
      points: [
        'Veja na hora o que os outros escrevem e em que ponto do '
            'documento eles estão',
        'Todos podem escrever <b>ao mesmo tempo</b>: as alterações se '
            'juntam sozinhas',
        'Até <b>8 pessoas</b> por sala',
      ],
    ),
    AboutSection(
      title: 'Só entra quem tem o convite',
      points: [
        'Toda sala tem uma <b>senha</b>: o app sugere uma, ou você '
            'escolhe a sua',
        'Envie um link, e quem receber pode entrar pelo app ou por um '
            'navegador',
      ],
    ),
    AboutSection(
      title: 'Também funciona offline',
      points: [
        'Continue escrevendo <b>sem conexão</b>',
        'Suas alterações chegam aos outros quando vocês voltarem a '
            'ficar online ao mesmo tempo',
      ],
    ),
    AboutSection(
      title: 'Para anotações, listas e roteiros de viagem',
      points: [
        'Títulos, negrito, listas, tabelas e imagens',
        'Botões para as formatações mais comuns e uma prévia do documento '
            'pronto',
        'Histórico de versões: veja como o documento estava depois de '
            'cada alteração',
        'Exportação em PDF, página web ou arquivo de texto',
        'Tema claro e escuro',
      ],
    ),
    AboutSection(
      title: 'É bom saber',
      points: [
        'Para receber as alterações, vocês precisam estar online ao mesmo '
            'tempo',
        'Um servidor ajuda os dispositivos a se encontrarem, mas não '
            'recebe os documentos',
        'Os dispositivos se conectam diretamente, então quem está em uma '
            'sala pode ver o endereço IP dos outros. Algumas redes bloqueiam '
            'essas conexões',
        'Quem entra recebe todo o histórico, <b>inclusive o texto '
            'apagado</b>: convide só pessoas de confiança',
        'Documentos e senhas ficam salvos no dispositivo <b>sem '
            'criptografia</b>',
      ],
    ),
  ],
  closing:
      'O app está disponível em português, inglês, alemão, espanhol, '
      'francês e italiano.',
);
