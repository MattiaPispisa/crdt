// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'package:greyhound_core/greyhound_core.dart';

import 'package:greyhound_markdown_client/about/about_de.dart';
import 'package:greyhound_markdown_client/about/about_en.dart';
import 'package:greyhound_markdown_client/about/about_es.dart';
import 'package:greyhound_markdown_client/about/about_fr.dart';
import 'package:greyhound_markdown_client/about/about_it.dart';
import 'package:greyhound_markdown_client/about/about_pt.dart';

/// The page on what the app is, in the languages it is written in.
const Localized<AboutText> greyhoundAbout = Localized(
  en: aboutEn,
  de: aboutDe,
  es: aboutEs,
  fr: aboutFr,
  it: aboutIt,
  pt: aboutPt,
);
