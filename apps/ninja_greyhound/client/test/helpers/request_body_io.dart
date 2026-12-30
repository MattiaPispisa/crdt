// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

String requestBody(http.Request request) =>
    utf8.decode(gzip.decode(request.bodyBytes));
