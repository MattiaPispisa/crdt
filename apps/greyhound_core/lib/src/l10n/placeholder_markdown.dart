// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'package:flutter/widgets.dart';

import 'package:greyhound_core/src/greyhound_config.dart';

/// The welcome document of the app that [config] describes, for [locale]: the
/// app name, its intro and a showcase of the markdown features.
/// It falls back to English for a language it is not written in.
///
/// It is shown while a room is empty, and is never written into the shared
/// document.
///
/// The text is in Dart, outside the ARB files, because it has a Dart code
/// fence: gen-l10n reads a `{` as the start of a placeholder.
String placeholderMarkdown(Locale locale, {required GreyhoundConfig config}) {
  final body = switch (locale.languageCode) {
    'de' => _kPlaceholderDe,
    'es' => _kPlaceholderEs,
    'fr' => _kPlaceholderFr,
    'it' => _kPlaceholderIt,
    'pt' => _kPlaceholderPt,
    _ => _kPlaceholderEn,
  };
  return '# ${config.appName}\n\n${config.welcomeIntro.of(locale)}\n\n$body';
}

/// The English body of [placeholderMarkdown], below the title and the intro.
/// The code sample, the links and the `crdt_lf` API names are the same in every
/// language.
const String _kPlaceholderEn = '''
![crdt_lf](https://raw.githubusercontent.com/MattiaPispisa/crdt/main/assets/images/logo.png)

## Formatting
Use the toolbar or type Markdown: **bold**, *italic*, ~~strikethrough~~ and
`inline code`. Use `#` to `###` for headings.

## Lists
- Bullet points
- with nested steps
  1. first
  2. second

> With CRDTs, everyone can type at once and still end up with the same text — no
> locks, no conflicts.

## Code
Code blocks have syntax highlighting:

```dart
void main() {
  final doc = CRDTDocument();
  final text = CRDTFugueTextHandler(doc, 'content');
  text.insert(0, 'Hello, collaborative world!');
  print(text.value);
}
```

## Tables
| Feature       | Supported |
| ------------- | :-------: |
| Live cursors  |    yes    |
| Offline edits |    yes    |
| Conflict-free |    yes    |

---
Start typing to make it yours — this sample document disappears as soon as the
room has any content.
''';

/// The Italian [_kPlaceholderEn].
const String _kPlaceholderIt = '''
![crdt_lf](https://raw.githubusercontent.com/MattiaPispisa/crdt/main/assets/images/logo.png)

## Formattazione
Usa la barra degli strumenti o scrivi direttamente in Markdown: **grassetto**,
*corsivo*, ~~barrato~~ e `codice inline`. Per i titoli usa da `#` a `###`.

## Elenchi
- Un elenco puntato
- con dentro un elenco numerato
  1. primo punto
  2. secondo punto

> Con i CRDT tutti possono scrivere nello stesso momento e alla fine si ritrovano
> con lo stesso testo: nessuna attesa, nessun conflitto.

## Codice
I blocchi di codice sono colorati in base al linguaggio:

```dart
void main() {
  final doc = CRDTDocument();
  final text = CRDTFugueTextHandler(doc, 'content');
  text.insert(0, 'Hello, collaborative world!');
  print(text.value);
}
```

## Tabelle
| Funzione               | Supportata |
| ---------------------- | :--------: |
| Cursori in tempo reale |     sì     |
| Modifiche offline      |     sì     |
| Unione senza conflitti |     sì     |

---
Ora tocca a te: appena inizi a scrivere, questo documento di esempio sparisce.
''';

/// The German [_kPlaceholderEn].
const String _kPlaceholderDe = '''
![crdt_lf](https://raw.githubusercontent.com/MattiaPispisa/crdt/main/assets/images/logo.png)

## Formatierung
Nutze die Symbolleiste oder schreib direkt in Markdown: **fett**, *kursiv*,
~~durchgestrichen~~ und `Inline-Code`. Für Überschriften gibt es `#` bis `###`.

## Listen
- Eine Aufzählung
- mit einer nummerierten Liste darin
  1. erster Punkt
  2. zweiter Punkt

> Mit CRDTs können alle gleichzeitig schreiben und haben am Ende trotzdem
> denselben Text: kein Warten, keine Konflikte.

## Code
Codeblöcke werden je nach Sprache farbig hervorgehoben:

```dart
void main() {
  final doc = CRDTDocument();
  final text = CRDTFugueTextHandler(doc, 'content');
  text.insert(0, 'Hello, collaborative world!');
  print(text.value);
}
```

## Tabellen
| Funktion                      | Unterstützt |
| ----------------------------- | :---------: |
| Live-Cursor                   |     ja      |
| Offline-Bearbeitung           |     ja      |
| Zusammenführen ohne Konflikte |     ja      |

---
Jetzt bist du dran: Sobald du etwas schreibst, verschwindet dieses
Beispieldokument.
''';

/// The Spanish [_kPlaceholderEn].
const String _kPlaceholderEs = '''
![crdt_lf](https://raw.githubusercontent.com/MattiaPispisa/crdt/main/assets/images/logo.png)

## Formato
Usa la barra de herramientas o escribe directamente en Markdown: **negrita**,
*cursiva*, ~~tachado~~ y `código en línea`. Para los títulos, usa de `#` a `###`.

## Listas
- Una lista con viñetas
- con una lista numerada dentro
  1. primer punto
  2. segundo punto

> Con los CRDT, todos pueden escribir a la vez y terminar con el mismo texto:
> sin esperas y sin conflictos.

## Código
Los bloques de código se colorean según el lenguaje:

```dart
void main() {
  final doc = CRDTDocument();
  final text = CRDTFugueTextHandler(doc, 'content');
  text.insert(0, 'Hello, collaborative world!');
  print(text.value);
}
```

## Tablas
| Función                 | Disponible |
| ----------------------- | :--------: |
| Cursores en tiempo real |     sí     |
| Edición sin conexión    |     sí     |
| Fusión sin conflictos   |     sí     |

---
Ahora te toca a ti: en cuanto empieces a escribir, este documento de ejemplo
desaparecerá.
''';

/// The French [_kPlaceholderEn].
const String _kPlaceholderFr = '''
![crdt_lf](https://raw.githubusercontent.com/MattiaPispisa/crdt/main/assets/images/logo.png)

## Mise en forme
Utilisez la barre d’outils ou écrivez directement en Markdown : **gras**,
*italique*, ~~barré~~ et `code`. Pour les titres, tapez `#`, `##` ou `###`.

## Listes
- Une liste à puces
- qui contient une liste numérotée
  1. premier élément
  2. deuxième élément

> Avec les CRDT, tout le monde peut écrire en même temps et obtient le même
> texte à la fin, sans attente ni conflit.

## Code
Les blocs de code sont colorés selon le langage :

```dart
void main() {
  final doc = CRDTDocument();
  final text = CRDTFugueTextHandler(doc, 'content');
  text.insert(0, 'Hello, collaborative world!');
  print(text.value);
}
```

## Tableaux
| Fonctionnalité           | Prise en charge |
| ------------------------ | :-------------: |
| Curseurs en temps réel   |       oui       |
| Modifications hors ligne |       oui       |
| Fusion sans conflit      |       oui       |

---
À vous de jouer : dès que vous commencerez à écrire, ce document d’exemple
disparaîtra.
''';

/// The Portuguese [_kPlaceholderEn].
const String _kPlaceholderPt = '''
![crdt_lf](https://raw.githubusercontent.com/MattiaPispisa/crdt/main/assets/images/logo.png)

## Formatação
Use a barra de ferramentas ou escreva direto em Markdown: **negrito**,
*itálico*, ~~tachado~~ e `código inline`. Para os títulos, use de `#` a `###`.

## Listas
- Uma lista com marcadores
- com uma lista numerada dentro
  1. primeiro item
  2. segundo item

> Com CRDTs, todo mundo pode escrever ao mesmo tempo e, no final, ter o mesmo
> texto: sem espera e sem conflitos.

## Código
Os blocos de código são coloridos de acordo com a linguagem:

```dart
void main() {
  final doc = CRDTDocument();
  final text = CRDTFugueTextHandler(doc, 'content');
  text.insert(0, 'Hello, collaborative world!');
  print(text.value);
}
```

## Tabelas
| Recurso                 | Disponível |
| ----------------------- | :--------: |
| Cursores em tempo real  |    sim     |
| Edição offline          |    sim     |
| Mesclagem sem conflitos |    sim     |

---
Agora é com você: comece a escrever e este documento de exemplo desaparece.
''';
