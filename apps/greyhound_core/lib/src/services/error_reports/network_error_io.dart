// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:io';

bool isNetworkError(Object error) =>
    error is SocketException ||
    error is HttpException ||
    error is TlsException ||
    error is WebSocketException;
