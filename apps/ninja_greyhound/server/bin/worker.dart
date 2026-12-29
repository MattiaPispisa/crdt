// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'package:greyhound_worker/cloudflare.dart';
import 'package:ninja_greyhound_server/ninja_greyhound_server.dart';

void main() => registerWorker(createSignalingRoom);
