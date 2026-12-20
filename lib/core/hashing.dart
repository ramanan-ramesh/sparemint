import 'dart:convert';

import 'package:crypto/crypto.dart';

String sha256Hex(String input) => sha256.convert(utf8.encode(input)).toString();

/// Stable hash of an ordered list of parts. Null parts are kept as empty
/// segments so that positions never shift.
String hashParts(List<Object?> parts) =>
    sha256Hex(parts.map((part) => part?.toString() ?? '').join('\u001f'));
