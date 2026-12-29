// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'package:flutter/foundation.dart';

/// The text of the page on what an app is, in one language.
///
/// Every text can mark words with the tags of `rich_i18n`.
@immutable
class AboutText {
  /// A page with an [intro], some [sections] and a [closing] line.
  const AboutText({
    required this.intro,
    required this.sections,
    required this.closing,
  });

  /// The paragraphs before the first section.
  final List<String> intro;

  /// The titled lists of the page.
  final List<AboutSection> sections;

  /// The line that ends the page.
  final String closing;
}

/// A titled list of an [AboutText].
@immutable
class AboutSection {
  /// A list of [points] under [title].
  const AboutSection({required this.title, required this.points});

  /// The title of the list.
  final String title;

  /// The items of the list.
  final List<String> points;
}
