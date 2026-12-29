// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'package:greyhound_core/greyhound_core.dart';

import 'package:greyhound_markdown_client/about/about_en.dart';
import 'package:greyhound_markdown_client/about/about_it.dart';

/// The page on what the app is, in the languages it is written in.
const Localized<AboutText> greyhoundAbout = Localized(en: aboutEn, it: aboutIt);
