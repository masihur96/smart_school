import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

class BanglaTextSpec {
  final String text;
  final double fontSize;
  final bool bold;
  final Color color;
  final pw.TextAlign textAlign;
  final double maxWidth;

  const BanglaTextSpec(
    this.text, {
    this.fontSize = 10.0,
    this.bold = false,
    this.color = Colors.black,
    this.textAlign = pw.TextAlign.left,
    this.maxWidth = 500.0,
  });
}

class _RenderedBanglaText {
  final Uint8List bytes;
  final double logicalWidth;
  final double logicalHeight;

  const _RenderedBanglaText(
    this.bytes,
    this.logicalWidth,
    this.logicalHeight,
  );
}

/// Renders Bengali (Bangla) text correctly inside PDF documents.
///
/// The Dart `pdf` package does NOT apply Unicode text shaping — it maps
/// codepoints to glyphs directly, which causes Bengali vowel signs (মাত্রা)
/// and conjunct consonants (যুক্তাক্ষর) to appear in the wrong positions.
///
/// Solution:
///   1. Render text through Flutter's ICU-based shaping engine (dart:ui).
///   2. Capture the result as a PNG image.
///   3. Embed as `pw.Image` in the PDF.
///
/// For Latin/ASCII text this class returns a normal `pw.Text` widget.
class BanglaTextRenderer {
  BanglaTextRenderer._();

  /// Bengali Unicode block: U+0980 – U+09FF
  static bool hasBengali(String text) =>
      text.runes.any((r) => r >= 0x0980 && r <= 0x09FF);

  static ui.TextAlign _toUiAlign(pw.TextAlign align) {
    switch (align) {
      case pw.TextAlign.center:
        return ui.TextAlign.center;
      case pw.TextAlign.right:
        return ui.TextAlign.right;
      case pw.TextAlign.justify:
        return ui.TextAlign.justify;
      case pw.TextAlign.left:
      case pw.TextAlign.start:
        return ui.TextAlign.left;
      case pw.TextAlign.end:
        return ui.TextAlign.right;
    }
  }

  static int _pdfColorToArgb(PdfColor color) {
    final a = (color.alpha * 255).round().clamp(0, 255);
    final r = (color.red * 255).round().clamp(0, 255);
    final g = (color.green * 255).round().clamp(0, 255);
    final b = (color.blue * 255).round().clamp(0, 255);
    return (a << 24) | (r << 16) | (g << 8) | b;
  }

  // ─── Core renderer ────────────────────────────────────────────────────────

  /// Renders [text] through Flutter's shaping engine and returns PNG bytes
  /// along with its logical dimensions.
  /// [pixelRatio] controls output resolution — 3.0 ≈ 300 DPI quality.
  static Future<_RenderedBanglaText?> _renderWithSize(
    String text, {
    double fontSize = 10.0,
    bool bold = false,
    Color color = Colors.black,
    pw.TextAlign textAlign = pw.TextAlign.left,
    double maxWidth = 800.0,
    double pixelRatio = 3.0,
  }) async {
    if (text.trim().isEmpty) return null;
    try {
      final scaledFontSize = fontSize * pixelRatio;
      final scaledMaxWidth = maxWidth * pixelRatio;

      // Using the bundled offline font to ensure perfect Bangla rendering
      // without needing an active internet connection to download Google Fonts.
      const fontFamily = 'NotoSansBengali';

      final paragraphStyle = ui.ParagraphStyle(
        textDirection: ui.TextDirection.ltr,
        textAlign: _toUiAlign(textAlign),
        fontFamily: fontFamily,
        fontSize: scaledFontSize,
        fontWeight: bold ? ui.FontWeight.bold : ui.FontWeight.normal,
        height: 1.35,
      );

      final textStyle = ui.TextStyle(
        fontFamily: fontFamily,
        fontSize: scaledFontSize,
        fontWeight: bold ? ui.FontWeight.bold : ui.FontWeight.normal,
        color: color,
        height: 1.35,
      );

      final builder = ui.ParagraphBuilder(paragraphStyle)
        ..pushStyle(textStyle)
        ..addText(text);

      final paragraph = builder.build()
        ..layout(ui.ParagraphConstraints(width: scaledMaxWidth));

      final w = (paragraph.maxIntrinsicWidth.ceil() + 6).clamp(1, 99999);
      final h = (paragraph.height.ceil() + 6).clamp(1, 99999);

      final recorder = ui.PictureRecorder();
      final canvas = ui.Canvas(
        recorder,
        Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble()),
      );

      // Re-layout to tight width when centered/right-aligned so alignment
      // is preserved within the tight image bounds.
      if (textAlign != pw.TextAlign.left && w < scaledMaxWidth) {
        paragraph.layout(ui.ParagraphConstraints(width: w.toDouble()));
      }

      canvas.drawParagraph(paragraph, const Offset(3, 3));
      paragraph.dispose();

      final picture = recorder.endRecording();
      final image = await picture.toImage(w, h);
      final byteData =
          await image.toByteData(format: ui.ImageByteFormat.png);
      image.dispose();

      final bytes = byteData?.buffer.asUint8List();
      if (bytes == null) return null;
      return _RenderedBanglaText(bytes, w / pixelRatio, h / pixelRatio);
    } catch (_) {
      return null;
    }
  }

  /// Renders [text] through Flutter's shaping engine and returns PNG bytes.
  /// [pixelRatio] controls output resolution — 3.0 ≈ 300 DPI quality.
  static Future<Uint8List?> renderToImageBytes(
    String text, {
    double fontSize = 10.0,
    bool bold = false,
    Color color = Colors.black,
    double maxWidth = 800.0,
    double pixelRatio = 3.0,
  }) async {
    final res = await _renderWithSize(
      text,
      fontSize: fontSize,
      bold: bold,
      color: color,
      maxWidth: maxWidth,
      pixelRatio: pixelRatio,
    );
    return res?.bytes;
  }

  // ─── pw.Widget helpers ────────────────────────────────────────────────────

  /// Returns a [pw.Widget] that correctly displays [text] in a PDF.
  ///
  /// • No Bengali  → `pw.Text` (selectable text in PDF viewer).
  /// • Has Bengali → PNG image rendered via Flutter's shaping engine.
  static Future<pw.Widget> pdfWidget(
    String text, {
    double fontSize = 10.0,
    bool bold = false,
    Color color = Colors.black,
    pw.TextAlign textAlign = pw.TextAlign.left,
    int? maxLines,
    double maxWidth = 500.0,
    pw.TextStyle? fallbackStyle,
  }) async {
    if (text.isEmpty) return pw.SizedBox();

    if (!hasBengali(text)) {
      return pw.Text(
        text,
        style: fallbackStyle ??
            pw.TextStyle(
              fontSize: fontSize,
              fontWeight:
                  bold ? pw.FontWeight.bold : pw.FontWeight.normal,
            ),
        textAlign: textAlign,
        maxLines: maxLines,
      );
    }

    final bytes = await renderToImageBytes(
      text,
      fontSize: fontSize,
      bold: bold,
      color: color,
      maxWidth: maxWidth,
    );

    if (bytes == null) {
      return pw.Text(
        text,
        style: fallbackStyle ?? pw.TextStyle(fontSize: fontSize),
        textAlign: textAlign,
        maxLines: maxLines,
      );
    }

    return pw.Image(
      pw.MemoryImage(bytes),
      height: fontSize * 1.6,
      fit: pw.BoxFit.contain,
    );
  }

  /// A global cache to simplify usage in complex PDF builders.
  /// Call [preRenderBatchToGlobal] before building the PDF, then use [cachedWidget].
  static final Map<String, Uint8List?> _globalCache = {};

  /// Style-aware cache keyed by text, fontSize, bold, color, and alignment.
  static final Map<String, _RenderedBanglaText?> _styledCache = {};

  static String _styleKey(
    String text, {
    required double fontSize,
    required bool bold,
    required int colorArgb,
    required pw.TextAlign textAlign,
  }) =>
      '$text|${fontSize.toStringAsFixed(1)}|${bold ? 1 : 0}|$colorArgb|${textAlign.index}';

  /// Synchronous widget from pre-rendered bytes (use after [preRenderBatch]).
  static pw.Widget fromBytes(
    Uint8List? bytes,
    String fallbackText, {
    double fontSize = 10.0,
    bool bold = false,
    pw.TextStyle? style,
    pw.TextAlign textAlign = pw.TextAlign.left,
    PdfColor? color,
    int? maxLines,
  }) {
    if (bytes == null) {
      return pw.Text(
        fallbackText,
        textAlign: textAlign,
        maxLines: maxLines,
        style: style ??
            pw.TextStyle(
              fontSize: fontSize,
              fontWeight: bold ? pw.FontWeight.bold : pw.FontWeight.normal,
              color: color,
            ),
      );
    }
    final effectiveFontSize = style?.fontSize ?? fontSize;
    final lineCount = '\n'.allMatches(fallbackText).length + 1;
    return pw.Image(
      pw.MemoryImage(bytes),
      height: effectiveFontSize * 1.45 * lineCount,
      fit: pw.BoxFit.contain,
    );
  }

  /// Synchronous widget using the global or style-aware cache.
  static pw.Widget cachedWidget(
    String text, {
    double fontSize = 10.0,
    bool bold = false,
    pw.TextStyle? style,
    pw.TextAlign textAlign = pw.TextAlign.left,
    PdfColor? color,
    int? maxLines,
  }) {
    if (hasBengali(text)) {
      final effectiveFontSize = style?.fontSize ?? fontSize;
      final effectiveBold =
          style != null ? (style.fontWeight == pw.FontWeight.bold) : bold;
      final effectivePdfColor = style?.color ?? color;
      final colorArgb = effectivePdfColor != null
          ? _pdfColorToArgb(effectivePdfColor)
          : 0xFF000000;

      final key = _styleKey(
        text,
        fontSize: effectiveFontSize,
        bold: effectiveBold,
        colorArgb: colorArgb,
        textAlign: textAlign,
      );
      final styled = _styledCache[key];
      if (styled != null) {
        return pw.Image(
          pw.MemoryImage(styled.bytes),
          height: styled.logicalHeight,
          fit: pw.BoxFit.contain,
        );
      }
    }

    return fromBytes(
      _globalCache[text],
      text,
      fontSize: fontSize,
      bold: bold,
      style: style,
      textAlign: textAlign,
      color: color,
      maxLines: maxLines,
    );
  }

  /// Pre-renders a batch of styled strings in parallel into [_styledCache].
  static Future<void> preRenderStyledBatch(
    Iterable<BanglaTextSpec> specs,
  ) async {
    final Map<String, BanglaTextSpec> unique = {};
    for (final spec in specs) {
      if (spec.text.trim().isEmpty || !hasBengali(spec.text)) continue;
      final key = _styleKey(
        spec.text,
        fontSize: spec.fontSize,
        bold: spec.bold,
        colorArgb: spec.color.toARGB32(),
        textAlign: spec.textAlign,
      );
      unique.putIfAbsent(key, () => spec);
    }

    final entries = await Future.wait(
      unique.entries.map((e) async {
        final s = e.value;
        final rendered = await _renderWithSize(
          s.text,
          fontSize: s.fontSize,
          bold: s.bold,
          color: s.color,
          textAlign: s.textAlign,
          maxWidth: s.maxWidth,
        );
        return MapEntry(e.key, rendered);
      }),
    );

    for (final entry in entries) {
      _styledCache[entry.key] = entry.value;
    }
  }

  /// Pre-renders a batch of strings in parallel and stores them in the global cache.
  static Future<void> preRenderBatchToGlobal(
    Iterable<String> texts, {
    double fontSize = 10.0,
    bool bold = false,
    Color color = Colors.black,
    double maxWidth = 500.0,
  }) async {
    final unique = texts.toSet();
    final futures = unique.map(
      (t) async => MapEntry(
        t,
        hasBengali(t)
            ? await renderToImageBytes(
                t,
                fontSize: fontSize,
                bold: bold,
                color: color,
                maxWidth: maxWidth,
              )
            : null,
      ),
    );
    final entries = await Future.wait(futures);
    for (final entry in entries) {
      _globalCache[entry.key] = entry.value;
    }
  }

  /// Pre-renders a batch of strings in parallel BEFORE building PDF pages.
  /// Returns a map of `text → PNG bytes (null if text has no Bengali)`.
  static Future<Map<String, Uint8List?>> preRenderBatch(
    Iterable<String> texts, {
    double fontSize = 10.0,
    bool bold = false,
    Color color = Colors.black,
    double maxWidth = 500.0,
  }) async {
    final unique = texts.toSet();
    final futures = unique.map(
      (t) async => MapEntry(
        t,
        hasBengali(t)
            ? await renderToImageBytes(
                t,
                fontSize: fontSize,
                bold: bold,
                color: color,
                maxWidth: maxWidth,
              )
            : null,
      ),
    );
    final entries = await Future.wait(futures);
    return Map.fromEntries(entries);
  }
}
