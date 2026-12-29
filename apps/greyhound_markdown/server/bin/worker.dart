// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'package:greyhound_markdown_server/greyhound_markdown_server.dart';
import 'package:greyhound_worker/cloudflare.dart';

void main() => registerWorker(createRelayRoom);
