// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'package:flutter/material.dart';

import 'note_page.dart';

void main() {
  runApp(
    const MaterialApp(
      title: 'Note',
      // The signaling server of `../example`.
      home: NotePage(url: 'ws://localhost:8080'),
    ),
  );
}
