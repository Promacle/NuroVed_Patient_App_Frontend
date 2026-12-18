import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:image/image.dart' as img;

/// Pure-Dart text and image extractor for PDF documents.
///
/// Decodes and decompresses content streams (FlateDecode) directly,
/// extracting textual strings from PDF text layout operators and embedded
/// raster images without any cloud APIs, platform channels, or external binaries.
class PdfTextExtractor {
  PdfTextExtractor._();

  /// Extracts embedded raster image streams (e.g. DCTDecode JPEG pages or FlateDecode images)
  /// from scanned PDF bytes.
  static List<Uint8List> extractEmbeddedImages(Uint8List pdfBytes) {
    final images = <Uint8List>[];
    if (pdfBytes.length < 10) return images;

    // 1. Direct search in raw PDF bytes for standalone JPEG streams (DCTDecode)
    _findJpegsInBytes(pdfBytes, images);

    // 2. Stream-based search with Flate decompression
    try {
      final latin1String = latin1.decode(pdfBytes, allowInvalid: true);
      final streamRegex = RegExp(
        r'(<<[\s\S]*?>>)\s*stream[\r\n]+([\s\S]*?)[\r\n]+endstream',
      );
      for (final match in streamRegex.allMatches(latin1String)) {
        final dict = match.group(1) ?? '';
        final streamContent = match.group(2);
        if (streamContent == null || streamContent.isEmpty) continue;

        final rawStreamBytes = Uint8List.fromList(latin1.encode(streamContent));

        // If stream is compressed with FlateDecode or unknown, attempt decompression
        Uint8List? decompressed;
        try {
          decompressed = Uint8List.fromList(zlib.decode(rawStreamBytes));
        } catch (_) {
          // Not compressed or invalid zlib
        }

        if (decompressed != null && decompressed.isNotEmpty) {
          // Check for JPEG inside decompressed stream
          _findJpegsInBytes(decompressed, images);

          // Check if dictionary specifies an Image XObject with raw raster data
          if (dict.contains('/Subtype/Image') ||
              dict.contains('/Subtype /Image')) {
            final widthMatch = RegExp(r'/Width\s+(\d+)').firstMatch(dict);
            final heightMatch = RegExp(r'/Height\s+(\d+)').firstMatch(dict);
            if (widthMatch != null && heightMatch != null) {
              final w = int.tryParse(widthMatch.group(1)!);
              final h = int.tryParse(heightMatch.group(1)!);
              if (w != null && h != null && w > 20 && h > 20) {
                try {
                  img.Image? rasterImg;
                  if (decompressed.length == w * h * 3) {
                    rasterImg = img.Image.fromBytes(
                      width: w,
                      height: h,
                      bytes: decompressed.buffer,
                      numChannels: 3,
                    );
                  } else if (decompressed.length == w * h) {
                    rasterImg = img.Image.fromBytes(
                      width: w,
                      height: h,
                      bytes: decompressed.buffer,
                      numChannels: 1,
                    );
                  } else if (decompressed.length == w * h * 4) {
                    rasterImg = img.Image.fromBytes(
                      width: w,
                      height: h,
                      bytes: decompressed.buffer,
                      numChannels: 4,
                    );
                  }
                  if (rasterImg != null) {
                    final jpg = Uint8List.fromList(
                      img.encodeJpg(rasterImg, quality: 90),
                    );
                    if (!_containsEquivalentImage(images, jpg)) {
                      images.add(jpg);
                    }
                  }
                } catch (_) {}
              }
            }
          }
        }
      }
    } catch (_) {}

    return images;
  }

  static void _findJpegsInBytes(Uint8List bytes, List<Uint8List> results) {
    if (bytes.length < 10) return;
    int i = 0;
    while (i < bytes.length - 3) {
      if (bytes[i] == 0xFF && bytes[i + 1] == 0xD8 && bytes[i + 2] == 0xFF) {
        final start = i;
        int end = -1;
        int j = start + 2;
        while (j < bytes.length - 1) {
          if (bytes[j] == 0xFF && bytes[j + 1] == 0xD9) {
            end = j + 2;
            break;
          }
          j++;
        }
        if (end != -1 && (end - start) >= 64) {
          final imgBytes = bytes.sublist(start, end);
          results.add(imgBytes);
          i = end;
          continue;
        }
      }
      i++;
    }
  }

  static bool _containsEquivalentImage(
    List<Uint8List> list,
    Uint8List candidate,
  ) {
    for (final existing in list) {
      if (existing.length == candidate.length) {
        if (existing[0] == candidate[0] &&
            existing[existing.length ~/ 2] == candidate[candidate.length ~/ 2] &&
            existing[existing.length - 1] == candidate[candidate.length - 1]) {
          return true;
        }
      }
    }
    return false;
  }

  /// Extracts readable text from [pdfBytes] preserving page boundaries with '--- Page X ---'.
  ///
  /// Returns empty string if the PDF contains only rasterized images
  /// or if no selectable text streams are present.
  static String extractText(Uint8List pdfBytes) {
    if (pdfBytes.length < 5) return '';

    // Verify PDF header %PDF-
    if (pdfBytes[0] != 0x25 ||
        pdfBytes[1] != 0x50 ||
        pdfBytes[2] != 0x44 ||
        pdfBytes[3] != 0x46) {
      return '';
    }

    final buffer = StringBuffer();
    final latin1String = latin1.decode(pdfBytes, allowInvalid: true);

    // 1. Extract metadata dictionary /Title if present (excluding generic synthetic title)
    final titleRegex = RegExp(r'/Title\s*\(([^)]+)\)');
    final titleMatch = titleRegex.firstMatch(latin1String);
    if (titleMatch != null) {
      final title = _unescapePdfString(titleMatch.group(1)!);
      if (title.isNotEmpty && title != 'NuroVed Scanned Document') {
        buffer.writeln(title);
      }
    }

    // 2. Map all PDF objects: objId -> object content
    final objMap = <int, String>{};
    final objRegex = RegExp(r'(\d+)\s+\d+\s+obj\b([\s\S]*?)\bendobj');
    for (final m in objRegex.allMatches(latin1String)) {
      final id = int.tryParse(m.group(1)!);
      if (id != null) {
        objMap[id] = m.group(2)!;
      }
    }

    // 2. Find Page objects
    final pageObjects = <String>[];
    for (final entry in objMap.entries) {
      final body = entry.value;
      if (RegExp(r'/Type\s*/Page\b(?!\w)').hasMatch(body)) {
        pageObjects.add(body);
      }
    }

    const int maxExtractedCharacters = 250000;

    if (pageObjects.isNotEmpty) {
      int pageNum = 1;
      for (final pageBody in pageObjects) {
        if (buffer.length >= maxExtractedCharacters) break;

        final pageBuffer = StringBuffer();
        final contentsMatch = RegExp(
          r'/Contents\s*(\d+\s+\d+\s+R|\[[^\]]+\])',
        ).firstMatch(pageBody);
        final streamObjIds = <int>[];
        if (contentsMatch != null) {
          final contentsVal = contentsMatch.group(1)!;
          final refRegex = RegExp(r'(\d+)\s+\d+\s+R');
          for (final rm in refRegex.allMatches(contentsVal)) {
            final refId = int.tryParse(rm.group(1)!);
            if (refId != null) streamObjIds.add(refId);
          }
        }

        if (streamObjIds.isNotEmpty) {
          for (final sId in streamObjIds) {
            final sBody = objMap[sId];
            if (sBody != null) {
              _extractStreamsFromString(sBody, pageBuffer, maxExtractedCharacters);
            }
          }
        } else {
          _extractStreamsFromString(pageBody, pageBuffer, maxExtractedCharacters);
        }

        final pageText = pageBuffer.toString().trim();
        if (pageText.isNotEmpty) {
          if (buffer.isNotEmpty) buffer.writeln();
          buffer.writeln('--- Page $pageNum ---');
          buffer.writeln(pageText);
        }
        pageNum++;
      }
    } else {
      final fallbackBuffer = StringBuffer();
      _extractStreamsFromString(latin1String, fallbackBuffer, maxExtractedCharacters);
      final fallbackText = fallbackBuffer.toString().trim();
      if (fallbackText.isNotEmpty) {
        buffer.writeln('--- Page 1 ---');
        buffer.writeln(fallbackText);
      }
    }

    return _cleanExtractedText(buffer.toString());
  }

  static void _extractStreamsFromString(
    String source,
    StringBuffer buffer,
    int maxCharacters,
  ) {
    final streamRegex = RegExp(r'stream[\r\n]+([\s\S]*?)[\r\n]+endstream');
    for (final match in streamRegex.allMatches(source)) {
      if (buffer.length >= maxCharacters) break;
      final streamContent = match.group(1);
      if (streamContent == null || streamContent.isEmpty) continue;

      final streamBytes = Uint8List.fromList(latin1.encode(streamContent));
      List<int> decompressed;
      try {
        decompressed = zlib.decode(streamBytes);
      } catch (_) {
        decompressed = streamBytes;
      }

      if (decompressed.isNotEmpty) {
        final decodedContent = latin1.decode(decompressed, allowInvalid: true);
        _extractTextFromContentStream(decodedContent, buffer, maxCharacters);
      }
    }
  }

  static void _extractTextFromContentStream(
    String content,
    StringBuffer output,
    int maxCharacters,
  ) {
    final opRegex = RegExp(
      r'(?:([-\d\.]+)\s+([-\d\.]+)\s+(?:Td|TD))|\(((?:[^\\)]|\\.)*)\)\s*(Tj|\x27|")|<([0-9a-fA-F\s]+)>\s*(Tj|\x27|")|\[([\s\S]*?)\]\s*TJ|(\bT\*\b)',
    );

    final innerTokenRegex = RegExp(
      r'\(((?:[^\\)]|\\.)*)\)|<([0-9a-fA-F\s]+)>',
    );

    double? lastY;

    for (final m in opRegex.allMatches(content)) {
      if (output.length >= maxCharacters) break;
      if (m.group(1) != null && m.group(2) != null) {
        final ty = double.tryParse(m.group(2)!);
        if (ty != null) {
          if (lastY != null && (ty - lastY).abs() > 3.0) {
            output.writeln();
          }
          lastY = ty;
        }
      } else if (m.group(3) != null) {
        final text = _unescapePdfString(m.group(3)!);
        final op = m.group(4);
        output.write('$text ');
        if (op == "'" || op == '"') {
          output.writeln();
        }
      } else if (m.group(5) != null) {
        final text = _decodePdfHexString(m.group(5)!);
        final op = m.group(6);
        output.write('$text ');
        if (op == "'" || op == '"') {
          output.writeln();
        }
      } else if (m.group(7) != null) {
        final inner = m.group(7)!;
        for (final sm in innerTokenRegex.allMatches(inner)) {
          if (sm.group(1) != null) {
            output.write('${_unescapePdfString(sm.group(1)!)} ');
          } else if (sm.group(2) != null) {
            output.write('${_decodePdfHexString(sm.group(2)!)} ');
          }
        }
      } else if (m.group(8) != null) {
        output.writeln();
      }
    }
    output.writeln();
  }

  static String _decodePdfHexString(String hex) {
    final cleanHex = hex.replaceAll(RegExp(r'\s+'), '');
    final buffer = StringBuffer();
    for (int i = 0; i < cleanHex.length; i += 2) {
      if (i + 1 < cleanHex.length) {
        final byte = int.tryParse(cleanHex.substring(i, i + 2), radix: 16);
        if (byte != null &&
            ((byte >= 32 && byte <= 126) ||
                byte == 10 ||
                byte == 13 ||
                byte == 9)) {
          buffer.writeCharCode(byte);
        }
      } else {
        final byte = int.tryParse('${cleanHex[i]}0', radix: 16);
        if (byte != null &&
            ((byte >= 32 && byte <= 126) ||
                byte == 10 ||
                byte == 13 ||
                byte == 9)) {
          buffer.writeCharCode(byte);
        }
      }
    }
    return buffer.toString();
  }

  static String _unescapePdfString(String str) {
    return str
        .replaceAll(r'\(', '(')
        .replaceAll(r'\)', ')')
        .replaceAll(r'\\', '\\')
        .replaceAll(r'\n', '\n')
        .replaceAll(r'\r', ' ')
        .replaceAll(r'\t', ' ');
  }

  static String _cleanExtractedText(String text) {
    final lines = text.split('\n');
    final cleanedLines = <String>[];

    for (final line in lines) {
      final trimmed = line.trim();
      if (trimmed.isEmpty) continue;
      if (trimmed.startsWith('--- Page ') && trimmed.endsWith(' ---')) {
        cleanedLines.add(trimmed);
      } else if (_hasPrintableCharacters(trimmed)) {
        cleanedLines.add(trimmed);
      }
    }

    return cleanedLines.join('\n').trim();
  }

  static bool _hasPrintableCharacters(String str) {
    int printable = 0;
    for (int i = 0; i < str.length; i++) {
      final code = str.codeUnitAt(i);
      if ((code >= 32 && code <= 126) || code >= 160) {
        printable++;
      }
    }
    return printable >= (str.length * 0.7);
  }
}
