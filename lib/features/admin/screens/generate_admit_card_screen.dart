import 'dart:typed_data';
import 'package:flutter/services.dart';
import 'package:smart_school/l10n/app_localizations.dart';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:pdfx/pdfx.dart' as pdfx;
import 'package:printing/printing.dart';
import 'package:provider/provider.dart';
import 'package:smart_school/core/theme/app_colors.dart';
import 'package:smart_school/core/utils/bangla_text_renderer.dart';
import 'package:smart_school/core/utils/pdf_image_helper.dart';
import 'package:smart_school/features/auth/providers/auth_provider.dart';
import 'package:smart_school/models/school_models.dart';
import 'package:smart_school/models/student_model.dart';

import '../providers/setup_provider.dart';
import '../providers/student_provider.dart';

// ─────────────────────────────────────────────────────────────────────────────
// Enum - available admit card templates
// ─────────────────────────────────────────────────────────────────────────────
enum AdmitCardTemplate { classic, modern, minimal, compact, halfPage }

extension AdmitCardTemplateExt on AdmitCardTemplate {
  String get label {
    switch (this) {
      case AdmitCardTemplate.classic:
        return 'Classic';
      case AdmitCardTemplate.modern:
        return 'Modern';
      case AdmitCardTemplate.minimal:
        return 'Minimal';
      case AdmitCardTemplate.compact:
        return 'Compact\n(6/page)';
      case AdmitCardTemplate.halfPage:
        return 'Half Page\n(2/page)';
    }
  }

  IconData get icon {
    switch (this) {
      case AdmitCardTemplate.classic:
        return Icons.credit_card_outlined;
      case AdmitCardTemplate.modern:
        return Icons.style_outlined;
      case AdmitCardTemplate.minimal:
        return Icons.article_outlined;
      case AdmitCardTemplate.compact:
        return Icons.dashboard_outlined;
      case AdmitCardTemplate.halfPage:
        return Icons.view_agenda_outlined;
    }
  }

  Color get accentColor {
    switch (this) {
      case AdmitCardTemplate.classic:
        return Colors.deepPurple;
      case AdmitCardTemplate.modern:
        return const Color(0xFF1A237E);
      case AdmitCardTemplate.minimal:
        return Colors.blueGrey;
      case AdmitCardTemplate.compact:
        return Colors.teal;
      case AdmitCardTemplate.halfPage:
        return Colors.indigo;
    }
  }

  String get description {
    switch (this) {
      case AdmitCardTemplate.classic:
        return 'Formal letterhead with full schedule';
      case AdmitCardTemplate.modern:
        return 'Bold contemporary card design';
      case AdmitCardTemplate.minimal:
        return 'Elegant monochrome layout';
      case AdmitCardTemplate.compact:
        return '6 cards per page, no routine';
      case AdmitCardTemplate.halfPage:
        return '2 cards per page, clear UI';
    }
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Screen Widget
// ─────────────────────────────────────────────────────────────────────────────
class GenerateAdmitCardScreen extends StatefulWidget {
  final Exam exam;
  final List<Student> students;

  const GenerateAdmitCardScreen({
    super.key,
    required this.exam,
    required this.students,
  });

  @override
  State<GenerateAdmitCardScreen> createState() =>
      _GenerateAdmitCardScreenState();
}

class _GenerateAdmitCardScreenState extends State<GenerateAdmitCardScreen> {
  String? _selectedClassId;
  String? _selectedSectionId;
  late List<Student> _currentStudents;
  bool _isLoading = true;
  String? _errorMsg;
  Uint8List? _pdfBytes;
  pdfx.PdfControllerPinch? _pdfController;
  AdmitCardTemplate _selectedTemplate = AdmitCardTemplate.classic;
  final TextEditingController _instructionController = TextEditingController();
  String _topInstruction = '';
  List<Student> _allFetchedStudents = [];
  List<String> _excludedStudentIds = [];
  bool _showConfig = true;

  @override
  void dispose() {
    _instructionController.dispose();
    _pdfController?.dispose();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    _currentStudents = List.from(widget.students);
    _allFetchedStudents = List.from(widget.students);
    if (_currentStudents.isNotEmpty) {
      _selectedClassId = _currentStudents.first.classId;
      _selectedSectionId = _currentStudents.first.sectionId;
    } else if (widget.exam.assignments.isNotEmpty) {
      _selectedClassId = widget.exam.assignments.first.classId;
      _selectedSectionId = widget.exam.assignments.first.sectionId;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) => _generatePdf());
  }

  // ───────────────────────────────────────────────────────────────────────────
  // PDF generation controller
  // ───────────────────────────────────────────────────────────────────────────

  Future<void> _generatePdf() async {
    if (!mounted) return;
    setState(() => _isLoading = true);
    final school = context.read<AuthNotifier>().user?.school;
    try {
      final bytes = await _buildPdf(PdfPageFormat.a4, school);
      if (mounted) {
        setState(() {
          _pdfBytes = bytes;
          _pdfController?.dispose();
          _pdfController = pdfx.PdfControllerPinch(
            document: pdfx.PdfDocument.openData(bytes),
          );
          _isLoading = false;
          _errorMsg = null;
        });
      }
    } catch (e, st) {
      print('PDF Generation Error: $e');
      print(st);
      if (mounted) {
        setState(() {
          _isLoading = false;
          _errorMsg = e.toString();
        });
      }
    }
  }

  void _fetchStudents() {
    if (_selectedClassId == null) return;
    setState(() => _isLoading = true);
    context
        .read<StudentsNotifier>()
        .fetchStudentsBySection(
          classId: _selectedClassId!,
          sectionId: _selectedSectionId,
        )
        .then((_) {
          if (mounted) {
            setState(() {
              _excludedStudentIds.clear();
              _allFetchedStudents = List.from(
                context.read<StudentsNotifier>().students,
              );
              _currentStudents = List.from(_allFetchedStudents);
            });
            _generatePdf();
          }
        });
  }

  // ───────────────────────────────────────────────────────────────────────────
  // PDF document builder
  // ───────────────────────────────────────────────────────────────────────────

  Future<Uint8List> _buildPdf(PdfPageFormat format, School? school) async {
    // ── Resolve class / section display names ─────────────────────────────
    String resolvedClassName = 'N/A';
    if (_selectedClassId != null) {
      try {
        resolvedClassName = context
            .read<ClassSetupNotifier>()
            .classes
            .firstWhere((c) => c.id == _selectedClassId)
            .name;
      } catch (_) {
        // fall back to assignment name
        final a = widget.exam.assignments.firstWhere(
          (a) => a.classId == _selectedClassId,
          orElse: () => widget.exam.assignments.first,
        );
        resolvedClassName = a.className;
      }
    }
    String resolvedSectionName = 'N/A';
    if (_selectedSectionId != null) {
      try {
        resolvedSectionName = context
            .read<SectionSetupNotifier>()
            .sections
            .firstWhere((s) => s.id == _selectedSectionId)
            .name;
      } catch (_) {
        final a = widget.exam.assignments.firstWhere(
          (a) => a.sectionId == _selectedSectionId,
          orElse: () => widget.exam.assignments.first,
        );
        resolvedSectionName = a.sectionName ?? 'N/A';
      }
    }

    // ── School metadata ───────────────────────────────────────────────────
    final schoolName = school?.name ?? 'School Name';
    final schoolAddress = school?.address ?? '';
    final schoolPhone = school?.phone ?? '';
    final schoolEmail = school?.email ?? '';
    final schoolLogoUrl = school?.avatar ?? '';

    // ── PARALLEL: load fonts + school logo + all student avatars at once ──
    Future<pw.ImageProvider?> safeImage(String url) async {
      if (url.isEmpty) return null;
      try {
        return await PdfImageHelper.getCachedImageProvider(url);
      } catch (_) {
        return null;
      }
    }

    Future<pw.Font?> safeFont(Future<pw.Font> loader) async {
      try {
        return await loader;
      } catch (_) {
        return null;
      }
    }

    // Collect all futures simultaneously
    Future<pw.Font?> safeOfflineFont(String path) async {
      try {
        final data = await rootBundle.load(path);
        return pw.Font.ttf(data);
      } catch (_) {
        return null;
      }
    }

    final fontRegFuture = safeOfflineFont('assets/fonts/NotoSansBengali-Regular.ttf');
    final fontBoldFuture = safeOfflineFont('assets/fonts/NotoSansBengali-Bold.ttf');
    final latinRegFuture = safeFont(PdfGoogleFonts.notoSansRegular());
    final latinBoldFuture = safeFont(PdfGoogleFonts.notoSansBold());
    final signatureFontFuture = safeFont(PdfGoogleFonts.dancingScriptBold());
    final logoFuture = safeImage(schoolLogoUrl);

    final signatoryName =
        context.read<AuthNotifier>().user?.name ?? 'Principal';

    final studentIds = <String>[];
    final avatarFutures = <Future<pw.ImageProvider?>>[];
    for (final student in _currentStudents) {
      final url = student.user?.avatar ?? '';
      studentIds.add(student.userId);
      avatarFutures.add(safeImage(url));
    }

    // Wait for ALL in parallel - fastest possible loading
    final allResults = await Future.wait<Object?>([
      fontRegFuture,
      fontBoldFuture,
      latinRegFuture,
      latinBoldFuture,
      signatureFontFuture,
      logoFuture,
      ...avatarFutures,
    ]);

    final fontReg = allResults[0] as pw.Font?;
    final fontBold = allResults[1] as pw.Font?;
    final latinReg = allResults[2] as pw.Font?;
    final latinBold = allResults[3] as pw.Font?;
    final signatureFont = allResults[4] as pw.Font?;
    final schoolLogo = allResults[5] as pw.ImageProvider?;
    final Map<String, pw.ImageProvider> avatars = {};
    for (var i = 0; i < studentIds.length; i++) {
      final img = allResults[6 + i] as pw.ImageProvider?;
      if (img != null) avatars[studentIds[i]] = img;
    }

    // ── Build per-student subject list ────────────────────────────────────
    List<ExamAssignment> subjectsForStudent(Student student) {
      final Set<String> studentClassIds = {
        student.classId,
        ...?student.user?.classIds,
        ...student.embeddedClasses.map((c) => c.id),
      }.where((id) => id.isNotEmpty).toSet();

      return widget.exam.assignments
          .where((a) => studentClassIds.contains(a.classId))
          .toList()
        ..sort((a, b) => a.date.compareTo(b.date));
    }

    // ── Pre-render all strings that may contain Bengali (with exact styles) ─
    final styledSpecs = <BanglaTextSpec>[];
    void addAllVariants(
      String text, {
      List<double> fontSizes = const [8, 9, 10, 11, 13, 14, 16],
      List<Color> colors = const [Colors.black],
      pw.TextAlign textAlign = pw.TextAlign.left,
    }) {
      if (text.trim().isEmpty || !BanglaTextRenderer.hasBengali(text)) return;
      for (final fs in fontSizes) {
        for (final c in colors) {
          styledSpecs.add(BanglaTextSpec(
            text,
            fontSize: fs,
            bold: false,
            color: c,
            textAlign: textAlign,
            maxWidth: 400,
          ));
          styledSpecs.add(BanglaTextSpec(
            text,
            fontSize: fs,
            bold: true,
            color: c,
            textAlign: textAlign,
            maxWidth: 400,
          ));
        }
      }
    }

    final examNameUpper = widget.exam.name.toUpperCase();
    final schoolNameUpper = schoolName.toUpperCase();
    final issuedBySchool = 'Issued by $schoolName';
    final modernFooter =
        '$schoolName  |  Issued ${DateFormat('dd MMM yyyy').format(DateTime.now())}';

    addAllVariants(
      schoolName,
      fontSizes: const [7, 10, 12, 13, 16],
      colors: const [Colors.black, Colors.white],
      textAlign: pw.TextAlign.center,
    );
    addAllVariants(
      schoolNameUpper,
      fontSizes: const [7, 13, 14, 16],
      colors: const [Colors.black, Colors.white],
      textAlign: pw.TextAlign.center,
    );
    addAllVariants(
      schoolAddress,
      fontSizes: const [8, 8.5, 9, 10],
      colors: const [Colors.black, Colors.white, Color(0xFFC5CAE9), Color(0xFF616161)],
      textAlign: pw.TextAlign.center,
    );
    addAllVariants(
      widget.exam.name,
      fontSizes: const [5.5, 8.5, 10, 13, 14],
      colors: const [Colors.black, Colors.white],
      textAlign: pw.TextAlign.center,
    );
    addAllVariants(
      examNameUpper,
      fontSizes: const [8.5, 11, 13, 14],
      colors: const [Colors.black, Colors.white],
      textAlign: pw.TextAlign.center,
    );
    addAllVariants(_topInstruction, fontSizes: const [5.5, 8, 9, 10], textAlign: pw.TextAlign.center);
    addAllVariants(signatoryName, fontSizes: const [10, 14, 20]);
    addAllVariants(issuedBySchool, fontSizes: const [8, 9]);
    addAllVariants(modernFooter, fontSizes: const [8, 9]);

    final strings = <String>{
      schoolName,
      schoolNameUpper,
      schoolAddress,
      widget.exam.name,
      examNameUpper,
      resolvedClassName,
      resolvedSectionName,
      '$resolvedClassName - $resolvedSectionName',
      '$resolvedClassName  -  $resolvedSectionName',
      _topInstruction,
      signatoryName,
      issuedBySchool,
      modernFooter,
    };

    for (final student in _currentStudents) {
      final cn = student.className?.isNotEmpty == true
          ? student.className!
          : resolvedClassName;
      final sn = student.sectionName?.isNotEmpty == true
          ? student.sectionName!
          : resolvedSectionName;
      final sName = student.user?.name ?? 'Unknown';
      final combinedDash = '$cn - $sn';
      final combinedWideDash = '$cn  -  $sn';
      final phoneText =
          'Ph: ${student.guardianContact.isNotEmpty ? student.guardianContact : (student.user?.phone ?? 'N/A')}';

      strings.addAll([
        cn,
        sn,
        combinedDash,
        combinedWideDash,
        sName,
        student.rollId,
        phoneText,
        student.guardianContact,
      ]);

      addAllVariants(cn, fontSizes: const [8, 9.5, 10, 11]);
      addAllVariants(sn, fontSizes: const [8, 9.5, 10, 11]);
      addAllVariants(combinedDash, fontSizes: const [7, 8, 9.5, 10, 11]);
      addAllVariants(combinedWideDash, fontSizes: const [8, 9.5, 10, 11]);
      addAllVariants(
        sName,
        fontSizes: const [8.5, 9.5, 10, 11, 14],
        colors: const [Colors.black, Color(0xFF303F9F)],
      );
      if (sName.isNotEmpty) {
        addAllVariants(sName[0].toUpperCase(), fontSizes: const [18, 32]);
      }
      addAllVariants(student.rollId, fontSizes: const [7, 9, 9.5, 10]);

      final subs = subjectsForStudent(student);
      final Map<String, List<ExamAssignment>> grouped = {};
      for (final s in subs) {
        strings.add(s.subjectName);
        addAllVariants(s.subjectName, fontSizes: const [5, 7.5, 8.5, 9, 10]);
        final key = DateFormat('yyyy-MM-dd').format(s.date);
        grouped.putIfAbsent(key, () => []).add(s);
      }
      for (final group in grouped.values) {
        _sortAssignmentsByTime(group);
        final lines = _formatHalfPageSubjectLines(group);
        strings.add(lines);
        addAllVariants(
          lines,
          fontSizes: const [7.5, 8.5],
          colors: const [Colors.black, Color(0xFF212121)],
        );
      }
    }
    strings.removeWhere((s) => s.trim().isEmpty);
    await Future.wait([
      BanglaTextRenderer.preRenderBatchToGlobal(strings, fontSize: 10, maxWidth: 400),
      BanglaTextRenderer.preRenderStyledBatch(styledSpecs),
    ]);

    // ── Create document with Latin + Bengali fallback fonts ───────────────
    final fallbackFonts = <pw.Font>[
      if (fontReg != null) fontReg,
      if (fontBold != null) fontBold,
    ];
    final pdf = pw.Document(
      theme: (latinReg != null && latinBold != null)
          ? pw.ThemeData.withFont(
              base: latinReg,
              bold: latinBold,
              fontFallback: fallbackFonts,
            )
          : (fallbackFonts.isNotEmpty
              ? pw.ThemeData.base().copyWith(
                  defaultTextStyle: pw.TextStyle(fontFallback: fallbackFonts),
                )
              : null),
    );


    // ── HALF-PAGE: 2 cards per A4 page ──────────────────────────────────────
    if (_selectedTemplate == AdmitCardTemplate.halfPage) {
      const int perPage = 2;
      for (var i = 0; i < _currentStudents.length; i += perPage) {
        final pageStudents = _currentStudents.skip(i).take(perPage).toList();
        pdf.addPage(
          pw.Page(
            pageFormat: format,
            margin: const pw.EdgeInsets.all(20),
            build: (pw.Context ctx) {
              return pw.Column(
                crossAxisAlignment: pw.CrossAxisAlignment.stretch,
                children: [
                  pw.Expanded(
                    child: _buildHalfPageCard(
                      student: pageStudents[0],
                      className: pageStudents[0].className?.isNotEmpty == true
                          ? pageStudents[0].className!
                          : resolvedClassName,
                      sectionName:
                          pageStudents[0].sectionName?.isNotEmpty == true
                          ? pageStudents[0].sectionName!
                          : resolvedSectionName,
                      schoolName: schoolName,
                      schoolAddress: schoolAddress,
                      schoolPhone: schoolPhone,
                      schoolLogo: schoolLogo,
                      avatar: avatars[pageStudents[0].userId],
                      subjects: subjectsForStudent(pageStudents[0]),
                      instruction: _topInstruction,
                      signatoryName: signatoryName,
                      signatureFont: signatureFont,
                    ),
                  ),
                  if (pageStudents.length > 1) ...[
                    pw.SizedBox(height: 20),
                    pw.Expanded(
                      child: _buildHalfPageCard(
                        student: pageStudents[1],
                        className: pageStudents[1].className?.isNotEmpty == true
                            ? pageStudents[1].className!
                            : resolvedClassName,
                        sectionName:
                            pageStudents[1].sectionName?.isNotEmpty == true
                            ? pageStudents[1].sectionName!
                            : resolvedSectionName,
                        schoolName: schoolName,
                        schoolAddress: schoolAddress,
                        schoolPhone: schoolPhone,
                        schoolLogo: schoolLogo,
                        avatar: avatars[pageStudents[1].userId],
                        subjects: subjectsForStudent(pageStudents[1]),
                        instruction: _topInstruction,
                        signatoryName: signatoryName,
                        signatureFont: signatureFont,
                      ),
                    ),
                  ] else
                    pw.Expanded(child: pw.SizedBox()),
                ],
              );
            },
          ),
        );
      }
      return pdf.save();
    }

    // ── COMPACT: 6 cards per A4 page ──────────────────────────────────────
    if (_selectedTemplate == AdmitCardTemplate.compact) {
      const int perPage = 6;
      for (var i = 0; i < _currentStudents.length; i += perPage) {
        final pageStudents = _currentStudents.skip(i).take(perPage).toList();
        pdf.addPage(
          pw.Page(
            pageFormat: format,
            margin: const pw.EdgeInsets.all(20),
            build: (pw.Context ctx) {
              return pw.GridView(
                crossAxisCount: 2,
                crossAxisSpacing: 14,
                mainAxisSpacing: 14,
                childAspectRatio: 1.06,
                children: pageStudents.map((student) {
                  final cn = student.className?.isNotEmpty == true
                      ? student.className!
                      : resolvedClassName;
                  final sn = student.sectionName?.isNotEmpty == true
                      ? student.sectionName!
                      : resolvedSectionName;
                  final studentSubjects = subjectsForStudent(student);
                  return _buildCompactCard(
                    student: student,
                    className: cn,
                    sectionName: sn,
                    schoolName: schoolName,
                    schoolLogo: schoolLogo,
                    avatar: avatars[student.userId],
                    subjects: studentSubjects,
                    instruction: _topInstruction,
                    signatoryName: signatoryName,
                    signatureFont: signatureFont,
                  );
                }).toList(),
              );
            },
          ),
        );
      }
      return pdf.save();
    }

    // ── FULL-PAGE templates: one student per page ─────────────────────────
    for (final student in _currentStudents) {
      final className = student.className?.isNotEmpty == true
          ? student.className!
          : resolvedClassName;
      final sectionName = student.sectionName?.isNotEmpty == true
          ? student.sectionName!
          : resolvedSectionName;
      final studentSubjects = subjectsForStudent(student);
      final avatar = avatars[student.userId];

      pdf.addPage(
        pw.Page(
          pageFormat: format,
          margin: pw.EdgeInsets.zero,
          build: (pw.Context ctx) {
            switch (_selectedTemplate) {
              case AdmitCardTemplate.classic:
                return _buildClassicTemplate(
                  student: student,
                  className: className,
                  sectionName: sectionName,
                  schoolName: schoolName,
                  schoolAddress: schoolAddress,
                  schoolPhone: schoolPhone,
                  schoolEmail: schoolEmail,
                  schoolLogo: schoolLogo,
                  avatar: avatar,
                  subjects: studentSubjects,
                  signatoryName: signatoryName,
                  signatureFont: signatureFont,
                );
              case AdmitCardTemplate.modern:
                return _buildModernTemplate(
                  student: student,
                  className: className,
                  sectionName: sectionName,
                  schoolName: schoolName,
                  schoolAddress: schoolAddress,
                  schoolPhone: schoolPhone,
                  schoolEmail: schoolEmail,
                  schoolLogo: schoolLogo,
                  avatar: avatar,
                  subjects: studentSubjects,
                  signatoryName: signatoryName,
                  signatureFont: signatureFont,
                );
              case AdmitCardTemplate.minimal:
                return _buildMinimalTemplate(
                  student: student,
                  className: className,
                  sectionName: sectionName,
                  schoolName: schoolName,
                  schoolAddress: schoolAddress,
                  schoolPhone: schoolPhone,
                  schoolEmail: schoolEmail,
                  schoolLogo: schoolLogo,
                  avatar: avatar,
                  subjects: studentSubjects,
                  signatoryName: signatoryName,
                  signatureFont: signatureFont,
                );
              case AdmitCardTemplate.compact:
              case AdmitCardTemplate.halfPage:
                return pw.SizedBox(); // handled above
            }
          },
        ),
      );
    }

    return pdf.save();
  }

  // ═══════════════════════════════════════════════════════════════════════════
  // TEMPLATE 1 - CLASSIC  (redesigned for 15+ subjects on one A4 page)
  // ═══════════════════════════════════════════════════════════════════════════
  pw.Widget _buildClassicTemplate({
    required Student student,
    required String className,
    required String sectionName,
    required String schoolName,
    required String schoolAddress,
    required String schoolPhone,
    required String schoolEmail,
    required pw.ImageProvider? schoolLogo,
    required pw.ImageProvider? avatar,
    required List<ExamAssignment> subjects,
    String? signatoryName,
    pw.Font? signatureFont,
  }) {
    const primary = PdfColors.deepPurple800;
    const accent = PdfColors.amber700;
    const light = PdfColors.deepPurple50;

    final half = (subjects.length / 2).ceil();
    final leftSubjects = subjects.take(half).toList();
    final rightSubjects = subjects.skip(half).toList();

    pw.Widget subjectTable(List<ExamAssignment> rows, int startIndex) {
      if (rows.isEmpty) return pw.SizedBox();
      return pw.Table(
        border: pw.TableBorder.all(color: PdfColors.grey300, width: 0.5),
        columnWidths: const {
          0: pw.FixedColumnWidth(22),
          1: pw.FlexColumnWidth(2.5),
          2: pw.FlexColumnWidth(2.2),
        },
        children: [
          pw.TableRow(
            decoration: const pw.BoxDecoration(color: primary),
            children: [
              _tCell('#', isHeader: true, fontSize: 8.5),
              _tCell('Subject', isHeader: true, fontSize: 8.5),
              _tCell('Date / Day', isHeader: true, fontSize: 8.5),
            ],
          ),
          ...rows.asMap().entries.map((e) {
            final idx = startIndex + e.key;
            final a = e.value;
            final bg = idx.isEven ? PdfColors.white : light;
            return pw.TableRow(
              decoration: pw.BoxDecoration(color: bg),
              children: [
                _tCell('${idx + 1}', centered: true, fontSize: 8.5),
                _tCell(a.subjectName, fontSize: 8.5),
                _tCell(
                  '${DateFormat('dd/MM/yy').format(a.date)} (${DateFormat('EEE').format(a.date)})',
                  fontSize: 8.5,
                ),
              ],
            );
          }),
        ],
      );
    }

    return pw.Container(
      color: PdfColors.white,
      padding: const pw.EdgeInsets.fromLTRB(32, 24, 32, 24),
      child: pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.stretch,
        children: [
          // ── Header / Letterhead ─────────────────────────────────────────
          pw.Row(
            crossAxisAlignment: pw.CrossAxisAlignment.center,
            children: [
              if (schoolLogo != null)
                pw.Container(
                  width: 55,
                  height: 55,
                  margin: const pw.EdgeInsets.only(right: 15),
                  decoration: pw.BoxDecoration(
                    shape: pw.BoxShape.circle,
                    border: pw.Border.all(color: primary, width: 2),
                    image: pw.DecorationImage(
                      image: schoolLogo,
                      fit: pw.BoxFit.contain,
                    ),
                  ),
                ),
              pw.Expanded(
                child: pw.Column(
                  crossAxisAlignment: pw.CrossAxisAlignment.center,
                  children: [
                    BanglaTextRenderer.cachedWidget(
                      schoolName.toUpperCase(),
                      textAlign: pw.TextAlign.center,
                      style: pw.TextStyle(
                        color: primary,
                        fontWeight: pw.FontWeight.bold,
                        fontSize: 16,
                        letterSpacing: 1.2,
                      ),
                    ),
                    pw.SizedBox(height: 3),
                    if (schoolAddress.isNotEmpty)
                      BanglaTextRenderer.cachedWidget(
                        schoolAddress,
                        textAlign: pw.TextAlign.center,
                        style: const pw.TextStyle(
                          fontSize: 9,
                          color: PdfColors.grey700,
                        ),
                      ),
                    if (schoolPhone.isNotEmpty || schoolEmail.isNotEmpty) ...[
                      pw.SizedBox(height: 2),
                      BanglaTextRenderer.cachedWidget(
                        [
                          if (schoolPhone.isNotEmpty) 'Ph: $schoolPhone',
                          if (schoolEmail.isNotEmpty) 'Email: $schoolEmail',
                        ].join('   |   '),
                        textAlign: pw.TextAlign.center,
                        style: const pw.TextStyle(
                          fontSize: 8.5,
                          color: PdfColors.grey600,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              if (schoolLogo != null)
                pw.SizedBox(width: 70), // Balance logo on left
            ],
          ),

          pw.SizedBox(height: 8),
          pw.Container(height: 2.5, color: primary),
          pw.Container(height: 1.5, color: accent),
          pw.SizedBox(height: 12),

          // ── Title Section (Column layout) ──────────────────────────────
          pw.Column(
            crossAxisAlignment: pw.CrossAxisAlignment.center,
            children: [
              BanglaTextRenderer.cachedWidget(
                widget.exam.name.toUpperCase(),
                style: pw.TextStyle(
                  color: primary,
                  fontWeight: pw.FontWeight.bold,
                  fontSize: 13,
                  letterSpacing: 1.5,
                ),
              ),
              if (widget.exam.startDate != null) ...[
                pw.SizedBox(height: 4),
                BanglaTextRenderer.cachedWidget(
                  '${DateFormat('dd MMM yyyy').format(widget.exam.startDate!)}  -  ${DateFormat('dd MMM yyyy').format(widget.exam.endDate ?? widget.exam.startDate!)}',
                  style: const pw.TextStyle(
                    fontSize: 9.5,
                    color: PdfColors.grey700,
                  ),
                ),
              ],
              pw.SizedBox(height: 10),
              pw.Container(
                padding: const pw.EdgeInsets.symmetric(
                  horizontal: 24,
                  vertical: 6,
                ),
                decoration: pw.BoxDecoration(
                  color: primary,
                  borderRadius: const pw.BorderRadius.all(
                    pw.Radius.circular(6),
                  ),
                ),
                child: BanglaTextRenderer.cachedWidget(
                  'ADMIT CARD',
                  style: pw.TextStyle(
                    color: PdfColors.white,
                    fontWeight: pw.FontWeight.bold,
                    fontSize: 14,
                    letterSpacing: 5,
                  ),
                ),
              ),
            ],
          ),
          pw.SizedBox(height: 14),

          // ── Student info box (Professional grid) ───────────────────────
          pw.Container(
            padding: const pw.EdgeInsets.all(12),
            decoration: pw.BoxDecoration(
              border: pw.Border.all(color: PdfColors.grey400, width: 1),
              borderRadius: const pw.BorderRadius.all(pw.Radius.circular(8)),
            ),
            child: pw.Row(
              crossAxisAlignment: pw.CrossAxisAlignment.start,
              children: [
                pw.Container(
                  width: 80,
                  height: 100,
                  decoration: pw.BoxDecoration(
                    color: light,
                    borderRadius: const pw.BorderRadius.all(
                      pw.Radius.circular(6),
                    ),
                    border: pw.Border.all(color: PdfColors.grey400),
                  ),
                  child: avatar != null
                      ? pw.ClipRRect(
                          horizontalRadius: 5,
                          verticalRadius: 5,
                          child: pw.Image(avatar, fit: pw.BoxFit.cover),
                        )
                      : pw.Center(
                          child: BanglaTextRenderer.cachedWidget(
                            student.user?.name.isNotEmpty == true
                                ? student.user!.name[0].toUpperCase()
                                : '?',
                            style: pw.TextStyle(
                              fontSize: 32,
                              fontWeight: pw.FontWeight.bold,
                              color: primary,
                            ),
                          ),
                        ),
                ),
                pw.SizedBox(width: 16),
                pw.Expanded(
                  child: pw.Column(
                    crossAxisAlignment: pw.CrossAxisAlignment.start,
                    children: [
                      BanglaTextRenderer.cachedWidget(
                        student.user?.name ?? 'N/A',
                        style: pw.TextStyle(
                          fontSize: 14,
                          fontWeight: pw.FontWeight.bold,
                          color: primary,
                        ),
                      ),
                      pw.SizedBox(height: 10),
                      pw.Row(
                        children: [
                          pw.Expanded(
                            child: _classicField(
                              'Roll No.',
                              student.rollId,
                              primary: primary,
                              big: true,
                            ),
                          ),
                          pw.SizedBox(width: 12),
                          pw.Expanded(
                            child: _classicField(
                              'Class / Section',
                              '$className  -  $sectionName',
                              primary: primary,
                              big: true,
                            ),
                          ),
                        ],
                      ),
                      pw.SizedBox(height: 10),
                      pw.Row(
                        children: [
                          pw.Expanded(
                            child: _classicField(
                              'Contact',
                              student.guardianContact.isNotEmpty
                                  ? student.guardianContact
                                  : (student.user?.phone ?? 'N/A'),
                              primary: primary,
                              big: true,
                            ),
                          ),
                          pw.SizedBox(width: 12),
                          pw.Expanded(
                            child: _classicField(
                              'Email',
                              student.user?.email ?? 'N/A',
                              primary: primary,
                              big: true,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),

          pw.SizedBox(height: 16),

          if (_topInstruction.isNotEmpty) ...[
            pw.Container(
              width: double.infinity,
              padding: const pw.EdgeInsets.symmetric(
                horizontal: 12,
                vertical: 8,
              ),
              decoration: pw.BoxDecoration(
                color: PdfColors.amber50,
                border: pw.Border.all(color: accent, width: 1),
                borderRadius: const pw.BorderRadius.all(pw.Radius.circular(6)),
              ),
              child: BanglaTextRenderer.cachedWidget(
                _topInstruction,
                textAlign: pw.TextAlign.center,
                style: pw.TextStyle(
                  fontWeight: pw.FontWeight.bold,
                  fontSize: 10.5,
                  color: primary,
                ),
              ),
            ),
            pw.SizedBox(height: 16),
          ],

          // ── Schedule heading ────────────────────────────────────────────
          pw.Row(
            mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
            crossAxisAlignment: pw.CrossAxisAlignment.end,
            children: [
              BanglaTextRenderer.cachedWidget(
                'EXAMINATION SCHEDULE',
                style: pw.TextStyle(
                  fontWeight: pw.FontWeight.bold,
                  fontSize: 11,
                  color: primary,
                  letterSpacing: 1,
                ),
              ),
              pw.Container(
                padding: const pw.EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 4,
                ),
                decoration: pw.BoxDecoration(
                  color: accent,
                  borderRadius: const pw.BorderRadius.all(
                    pw.Radius.circular(4),
                  ),
                ),
                child: BanglaTextRenderer.cachedWidget(
                  '${subjects.length} Subject${subjects.length == 1 ? '' : 's'}',
                  style: pw.TextStyle(
                    fontSize: 8.5,
                    fontWeight: pw.FontWeight.bold,
                    color: PdfColors.black,
                  ),
                ),
              ),
            ],
          ),
          pw.SizedBox(height: 6),

          // ── 2-column subject table ──────────────────────────────────────
          if (subjects.isEmpty)
            pw.Container(
              padding: const pw.EdgeInsets.all(12),
              color: PdfColors.grey100,
              child: BanglaTextRenderer.cachedWidget(
                'No subjects scheduled.',
                style: const pw.TextStyle(
                  fontSize: 10,
                  color: PdfColors.grey600,
                ),
                textAlign: pw.TextAlign.center,
              ),
            )
          else
            pw.Row(
              crossAxisAlignment: pw.CrossAxisAlignment.start,
              children: [
                pw.Expanded(child: subjectTable(leftSubjects, 0)),
                pw.SizedBox(width: 10),
                pw.Expanded(child: subjectTable(rightSubjects, half)),
              ],
            ),

          pw.Spacer(),

          // ── Instructions ───────────────────────────────────────────────
          pw.Container(
            padding: const pw.EdgeInsets.all(12),
            decoration: pw.BoxDecoration(
              color: light,
              borderRadius: const pw.BorderRadius.all(pw.Radius.circular(6)),
              border: pw.Border.all(color: PdfColors.deepPurple200, width: 0.5),
            ),
            child: pw.Column(
              crossAxisAlignment: pw.CrossAxisAlignment.start,
              children: [
                BanglaTextRenderer.cachedWidget(
                  'IMPORTANT INSTRUCTIONS',
                  style: pw.TextStyle(
                    fontWeight: pw.FontWeight.bold,
                    fontSize: 9.5,
                    color: primary,
                    letterSpacing: 0.5,
                  ),
                ),
                pw.SizedBox(height: 6),
                pw.Wrap(
                  spacing: 24,
                  runSpacing: 4,
                  children: _instructions.asMap().entries.map((e) {
                    return pw.SizedBox(
                      width: 220,
                      child: BanglaTextRenderer.cachedWidget(
                        '${e.key + 1}.  ${e.value}',
                        style: const pw.TextStyle(
                          fontSize: 8,
                          color: PdfColors.grey800,
                        ),
                      ),
                    );
                  }).toList(),
                ),
              ],
            ),
          ),

          pw.SizedBox(height: 10),

          // ── Signatures ─────────────────────────────────────────────────
          pw.Row(
            mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
            crossAxisAlignment: pw.CrossAxisAlignment.end,
            children: [
              _sigBlock('Student Signature', primary),
              _sigBlock('Parent / Guardian', primary),
              _sigBlock(
                'Principal Signature',
                primary,
                signatoryName: signatoryName,
                signatureFont: signatureFont,
              ),
            ],
          ),

          pw.SizedBox(height: 8),
          pw.Container(height: 1.5, color: accent),
          pw.Container(height: 3, color: primary),
          pw.SizedBox(height: 4),
          pw.Row(
            mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
            children: [
              BanglaTextRenderer.cachedWidget(
                'Issued by $schoolName',
                style: const pw.TextStyle(
                  fontSize: 8,
                  color: PdfColors.grey600,
                ),
              ),
              BanglaTextRenderer.cachedWidget(
                'Date: ${DateFormat('dd MMM yyyy').format(DateTime.now())}',
                style: const pw.TextStyle(
                  fontSize: 8,
                  color: PdfColors.grey600,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  // ═══════════════════════════════════════════════════════════════════════════
  // TEMPLATE 2 - MODERN  (redesigned for 15+ subjects on one A4 page)
  // ═══════════════════════════════════════════════════════════════════════════
  pw.Widget _buildModernTemplate({
    required Student student,
    required String className,
    required String sectionName,
    required String schoolName,
    required String schoolAddress,
    required String schoolPhone,
    required String schoolEmail,
    required pw.ImageProvider? schoolLogo,
    required pw.ImageProvider? avatar,
    required List<ExamAssignment> subjects,
    String? signatoryName,
    pw.Font? signatureFont,
  }) {
    const primary = PdfColor.fromInt(0xFF1A237E);
    const secondary = PdfColor.fromInt(0xFF00695C);
    const accent = PdfColor.fromInt(0xFFFFA000);
    const bgLight = PdfColor.fromInt(0xFFF3F4FF);

    final half = (subjects.length / 2).ceil();
    final leftSubjects = subjects.take(half).toList();
    final rightSubjects = subjects.skip(half).toList();

    final rowColors = <PdfColor>[
      secondary,
      primary,
      const PdfColor.fromInt(0xFF6A1B9A),
      const PdfColor.fromInt(0xFF1565C0),
      const PdfColor.fromInt(0xFF558B2F),
      const PdfColor.fromInt(0xFF4E342E),
    ];

    pw.Widget modernSubjectTable(List<ExamAssignment> rows, int startIndex) {
      if (rows.isEmpty) return pw.SizedBox();
      return pw.Column(
        children: [
          pw.Container(
            padding: const pw.EdgeInsets.symmetric(horizontal: 5, vertical: 4),
            color: primary,
            child: pw.Row(
              children: [
                pw.SizedBox(
                  width: 20,
                  child: BanglaTextRenderer.cachedWidget(
                    '#',
                    style: pw.TextStyle(
                      color: PdfColors.white,
                      fontWeight: pw.FontWeight.bold,
                      fontSize: 8.5,
                    ),
                  ),
                ),
                pw.Expanded(
                  flex: 3,
                  child: BanglaTextRenderer.cachedWidget(
                    'Subject',
                    style: pw.TextStyle(
                      color: PdfColors.white,
                      fontWeight: pw.FontWeight.bold,
                      fontSize: 8.5,
                    ),
                  ),
                ),
                pw.Expanded(
                  flex: 2,
                  child: BanglaTextRenderer.cachedWidget(
                    'Date & Day',
                    style: pw.TextStyle(
                      color: PdfColors.white,
                      fontWeight: pw.FontWeight.bold,
                      fontSize: 8.5,
                    ),
                  ),
                ),
              ],
            ),
          ),
          ...rows.asMap().entries.map((e) {
            final idx = startIndex + e.key;
            final a = e.value;
            final color = rowColors[idx % rowColors.length];
            return pw.Container(
              decoration: pw.BoxDecoration(
                color: idx.isEven ? PdfColors.white : bgLight,
                border: const pw.Border(
                  bottom: pw.BorderSide(color: PdfColors.grey200, width: 0.3),
                ),
              ),
              child: pw.Row(
                children: [
                  pw.Container(
                    width: 20,
                    padding: const pw.EdgeInsets.symmetric(vertical: 4),
                    color: color,
                    child: pw.Center(
                      child: BanglaTextRenderer.cachedWidget(
                        '${idx + 1}',
                        style: pw.TextStyle(
                          color: PdfColors.white,
                          fontWeight: pw.FontWeight.bold,
                          fontSize: 8.5,
                        ),
                      ),
                    ),
                  ),
                  pw.Expanded(
                    flex: 3,
                    child: pw.Padding(
                      padding: const pw.EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 3,
                      ),
                      child: BanglaTextRenderer.cachedWidget(
                        a.subjectName,
                        style: pw.TextStyle(
                          fontWeight: pw.FontWeight.bold,
                          fontSize: 8.5,
                          color: primary,
                        ),
                        maxLines: 1,
                      ),
                    ),
                  ),
                  pw.Expanded(
                    flex: 2,
                    child: pw.Padding(
                      padding: const pw.EdgeInsets.symmetric(
                        horizontal: 4,
                        vertical: 3,
                      ),
                      child: BanglaTextRenderer.cachedWidget(
                        '${DateFormat('dd/MM/yy').format(a.date)} (${DateFormat('EEE').format(a.date)})',
                        style: const pw.TextStyle(
                          fontSize: 8.5,
                          color: PdfColors.grey700,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            );
          }),
        ],
      );
    }

    return pw.Stack(
      children: [
        pw.Positioned.fill(child: pw.Container(color: PdfColors.white)),
        pw.Positioned(
          top: 0,
          left: 0,
          right: 0,
          child: pw.SizedBox(height: 90, child: pw.Container(color: primary)),
        ),
        pw.Positioned(
          top: 0,
          right: 0,
          bottom: 0,
          child: pw.SizedBox(width: 6, child: pw.Container(color: secondary)),
        ),

        pw.Padding(
          padding: const pw.EdgeInsets.fromLTRB(26, 16, 36, 16),
          child: pw.Column(
            crossAxisAlignment: pw.CrossAxisAlignment.center,
            children: [
              // ── School header ───────────────────────────────────────────
              pw.Row(
                crossAxisAlignment: pw.CrossAxisAlignment.center,
                children: [
                  if (schoolLogo != null)
                    pw.Container(
                      width: 50,
                      height: 50,
                      margin: const pw.EdgeInsets.only(right: 12),
                      decoration: pw.BoxDecoration(
                        shape: pw.BoxShape.circle,
                        color: PdfColors.white,
                        border: pw.Border.all(color: accent, width: 2),
                        image: pw.DecorationImage(
                          image: schoolLogo,
                          fit: pw.BoxFit.contain,
                        ),
                      ),
                    ),
                  pw.Expanded(
                    child: pw.Column(
                      crossAxisAlignment: pw.CrossAxisAlignment.start,
                      children: [
                        BanglaTextRenderer.cachedWidget(
                          schoolName.toUpperCase(),
                          style: pw.TextStyle(
                            color: PdfColors.white,
                            fontWeight: pw.FontWeight.bold,
                            fontSize: 15,
                            letterSpacing: 0.5,
                          ),
                        ),
                        pw.SizedBox(height: 2),
                        if (schoolAddress.isNotEmpty)
                          BanglaTextRenderer.cachedWidget(
                            schoolAddress,
                            style: const pw.TextStyle(
                              color: PdfColors.indigo100,
                              fontSize: 8.5,
                            ),
                          ),
                        if (schoolPhone.isNotEmpty || schoolEmail.isNotEmpty)
                          BanglaTextRenderer.cachedWidget(
                            [
                              if (schoolPhone.isNotEmpty) schoolPhone,
                              if (schoolEmail.isNotEmpty) schoolEmail,
                            ].join('  |  '),
                            style: const pw.TextStyle(
                              color: PdfColors.indigo200,
                              fontSize: 8,
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ),

              pw.SizedBox(height: 24),

              // ── Title Section (like Classic) ────────────────────────────
              pw.Column(
                crossAxisAlignment: pw.CrossAxisAlignment.center,
                mainAxisAlignment: pw.MainAxisAlignment.center,
                children: [
                  pw.SizedBox(height: 24),
                  BanglaTextRenderer.cachedWidget(
                    widget.exam.name.toUpperCase(),
                    style: pw.TextStyle(
                      color: primary,
                      fontWeight: pw.FontWeight.bold,
                      fontSize: 13,
                      letterSpacing: 1.5,
                    ),
                  ),
                  if (widget.exam.startDate != null) ...[
                    pw.SizedBox(height: 4),
                    BanglaTextRenderer.cachedWidget(
                      '${DateFormat('dd MMM yyyy').format(widget.exam.startDate!)}  -  ${DateFormat('dd MMM yyyy').format(widget.exam.endDate ?? widget.exam.startDate!)}',
                      style: const pw.TextStyle(
                        fontSize: 9.5,
                        color: PdfColors.grey700,
                      ),
                    ),
                  ],
                  pw.SizedBox(height: 8),
                  pw.Container(
                    padding: const pw.EdgeInsets.symmetric(
                      horizontal: 20,
                      vertical: 6,
                    ),
                    decoration: pw.BoxDecoration(
                      color: accent,
                      borderRadius: const pw.BorderRadius.all(
                        pw.Radius.circular(6),
                      ),
                    ),
                    child: BanglaTextRenderer.cachedWidget(
                      'ADMIT CARD',
                      style: pw.TextStyle(
                        color: PdfColors.black,
                        fontWeight: pw.FontWeight.bold,
                        fontSize: 12,
                        letterSpacing: 4,
                      ),
                    ),
                  ),
                  pw.SizedBox(height: 24),
                ],
              ),

              pw.SizedBox(height: 16),

              // ── Student card ─────────────────────────────────────────────
              pw.Container(
                decoration: pw.BoxDecoration(
                  color: primary,
                  borderRadius: const pw.BorderRadius.all(
                    pw.Radius.circular(10),
                  ),
                  boxShadow: const [
                    pw.BoxShadow(
                      color: PdfColors.grey400,
                      blurRadius: 6,
                      offset: PdfPoint(0, 3),
                    ),
                  ],
                ),
                child: pw.Row(
                  crossAxisAlignment: pw.CrossAxisAlignment.center,
                  children: [
                    pw.Container(
                      width: 8,
                      height: 110,
                      decoration: const pw.BoxDecoration(
                        color: secondary,
                        borderRadius: pw.BorderRadius.only(
                          topLeft: pw.Radius.circular(10),
                          bottomLeft: pw.Radius.circular(10),
                        ),
                      ),
                    ),
                    pw.Container(
                      width: 80,
                      height: 96,
                      margin: const pw.EdgeInsets.all(10),
                      decoration: pw.BoxDecoration(
                        borderRadius: const pw.BorderRadius.all(
                          pw.Radius.circular(6),
                        ),
                        border: pw.Border.all(color: secondary, width: 1.5),
                        color: bgLight,
                      ),
                      child: avatar != null
                          ? pw.ClipRRect(
                              horizontalRadius: 5,
                              verticalRadius: 5,
                              child: pw.Image(avatar, fit: pw.BoxFit.cover),
                            )
                          : pw.Center(
                              child: BanglaTextRenderer.cachedWidget(
                                student.user?.name.isNotEmpty == true
                                    ? student.user!.name[0].toUpperCase()
                                    : '?',
                                style: pw.TextStyle(
                                  fontSize: 32,
                                  fontWeight: pw.FontWeight.bold,
                                  color: primary,
                                ),
                              ),
                            ),
                    ),
                    pw.Expanded(
                      child: pw.Padding(
                        padding: const pw.EdgeInsets.fromLTRB(6, 12, 12, 12),
                        child: pw.Column(
                          crossAxisAlignment: pw.CrossAxisAlignment.start,
                          children: [
                            BanglaTextRenderer.cachedWidget(
                              student.user?.name ?? 'N/A',
                              style: pw.TextStyle(
                                fontWeight: pw.FontWeight.bold,
                                fontSize: 15,
                                color: PdfColors.white,
                              ),
                            ),
                            pw.SizedBox(height: 8),
                            pw.Row(
                              children: [
                                pw.Expanded(
                                  child: _modernChip(
                                    Icons.tag,
                                    'Roll No.',
                                    student.rollId,
                                    PdfColors.black,
                                    big: true,
                                    whiteText: true,
                                  ),
                                ),
                                pw.SizedBox(width: 10),
                                pw.Expanded(
                                  child: _modernChip(
                                    Icons.school,
                                    'Class',
                                    '$className - $sectionName',
                                    PdfColors.black,
                                    big: true,
                                    whiteText: true,
                                  ),
                                ),
                              ],
                            ),
                            pw.SizedBox(height: 8),
                            pw.Row(
                              children: [
                                if (student.guardianContact.isNotEmpty)
                                  pw.Expanded(
                                    child: _modernChip(
                                      Icons.phone,
                                      'Contact',
                                      student.guardianContact,
                                      PdfColors.black,
                                      big: true,
                                      whiteText: true,
                                    ),
                                  ),
                                if (student.guardianContact.isNotEmpty)
                                  pw.SizedBox(width: 10),
                                if (student.user != null &&
                                    student.user!.email.isNotEmpty)
                                  pw.Expanded(
                                    child: _modernChip(
                                      Icons.email,
                                      'Email',
                                      student.user!.email,
                                      PdfColors.black,
                                      big: true,
                                      whiteText: true,
                                    ),
                                  ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),

              pw.SizedBox(height: 16),

              if (_topInstruction.isNotEmpty) ...[
                pw.Container(
                  width: double.infinity,
                  padding: const pw.EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 10,
                  ),
                  decoration: pw.BoxDecoration(
                    color: bgLight,
                    border: const pw.Border(
                      left: pw.BorderSide(color: secondary, width: 4),
                    ),
                  ),
                  child: BanglaTextRenderer.cachedWidget(
                    _topInstruction,
                    style: pw.TextStyle(
                      fontWeight: pw.FontWeight.bold,
                      fontSize: 10.5,
                      color: primary,
                    ),
                  ),
                ),
                pw.SizedBox(height: 16),
              ],

              // ── Schedule heading ──────────────────────────────────────────
              pw.Row(
                children: [
                  pw.Container(width: 4, height: 16, color: secondary),
                  pw.SizedBox(width: 8),
                  BanglaTextRenderer.cachedWidget(
                    'EXAMINATION SCHEDULE',
                    style: pw.TextStyle(
                      fontWeight: pw.FontWeight.bold,
                      fontSize: 11,
                      color: primary,
                      letterSpacing: 1,
                    ),
                  ),
                  pw.Spacer(),
                  pw.Container(
                    padding: const pw.EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 4,
                    ),
                    decoration: pw.BoxDecoration(
                      color: accent,
                      borderRadius: const pw.BorderRadius.all(
                        pw.Radius.circular(10),
                      ),
                    ),
                    child: BanglaTextRenderer.cachedWidget(
                      '${subjects.length} Subjects',
                      style: pw.TextStyle(
                        fontSize: 8.5,
                        fontWeight: pw.FontWeight.bold,
                        color: PdfColors.black,
                      ),
                    ),
                  ),
                ],
              ),
              pw.SizedBox(height: 6),

              // ── 2-col subject table ───────────────────────────────────────
              if (subjects.isEmpty)
                pw.Container(
                  padding: const pw.EdgeInsets.all(12),
                  color: bgLight,
                  child: BanglaTextRenderer.cachedWidget(
                    'No subjects scheduled.',
                    style: const pw.TextStyle(
                      fontSize: 10,
                      color: PdfColors.grey600,
                    ),
                  ),
                )
              else
                pw.Row(
                  crossAxisAlignment: pw.CrossAxisAlignment.start,
                  children: [
                    pw.Expanded(child: modernSubjectTable(leftSubjects, 0)),
                    pw.SizedBox(width: 10),
                    pw.Expanded(child: modernSubjectTable(rightSubjects, half)),
                  ],
                ),

              pw.Spacer(),

              // ── Instructions ──────────────────────────────────────────────
              pw.Container(
                padding: const pw.EdgeInsets.all(12),
                decoration: pw.BoxDecoration(
                  color: bgLight,
                  borderRadius: const pw.BorderRadius.all(
                    pw.Radius.circular(6),
                  ),
                  border: pw.Border.all(color: PdfColors.indigo100, width: 0.5),
                ),
                child: pw.Column(
                  crossAxisAlignment: pw.CrossAxisAlignment.start,
                  children: [
                    BanglaTextRenderer.cachedWidget(
                      'INSTRUCTIONS',
                      style: pw.TextStyle(
                        fontWeight: pw.FontWeight.bold,
                        fontSize: 9.5,
                        color: primary,
                        letterSpacing: 0.5,
                      ),
                    ),
                    pw.SizedBox(height: 6),
                    pw.Wrap(
                      spacing: 24,
                      runSpacing: 4,
                      children: _instructions.asMap().entries.map((e) {
                        return pw.SizedBox(
                          width: 220,
                          child: BanglaTextRenderer.cachedWidget(
                            '${e.key + 1}.  ${e.value}',
                            style: const pw.TextStyle(
                              fontSize: 8,
                              color: PdfColors.grey800,
                            ),
                          ),
                        );
                      }).toList(),
                    ),
                  ],
                ),
              ),
              pw.SizedBox(height: 10),

              // ── Signatures + barcode ──────────────────────────────────────
              pw.Row(
                crossAxisAlignment: pw.CrossAxisAlignment.end,
                mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                children: [
                  _sigBlock('Student Signature', primary),
                  pw.Column(
                    children: [
                      pw.BarcodeWidget(
                        data: student.userId.isNotEmpty
                            ? student.userId
                            : student.rollId,
                        barcode: pw.Barcode.code128(),
                        width: 90,
                        height: 26,
                        drawText: false,
                        color: primary,
                      ),
                      pw.SizedBox(height: 4),
                      BanglaTextRenderer.cachedWidget(
                        student.rollId,
                        style: const pw.TextStyle(
                          fontSize: 8,
                          color: PdfColors.grey600,
                        ),
                      ),
                    ],
                  ),
                  _sigBlock(
                    'Principal Signature',
                    primary,
                    signatoryName: signatoryName,
                    signatureFont: signatureFont,
                  ),
                ],
              ),

              pw.SizedBox(height: 10),

              // ── Footer ────────────────────────────────────────────────────
              pw.Container(
                padding: const pw.EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 8,
                ),
                decoration: const pw.BoxDecoration(color: primary),
                child: pw.Row(
                  mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                  children: [
                    BanglaTextRenderer.cachedWidget(
                      '$schoolName  |  Issued ${DateFormat('dd MMM yyyy').format(DateTime.now())}',
                      style: const pw.TextStyle(
                        fontSize: 8.5,
                        color: PdfColors.white,
                      ),
                    ),
                    BanglaTextRenderer.cachedWidget(
                      'NOT VALID WITHOUT OFFICIAL SEAL',
                      style: pw.TextStyle(
                        fontSize: 8.5,
                        color: accent,
                        fontWeight: pw.FontWeight.bold,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  // ═══════════════════════════════════════════════════════════════════════════
  // TEMPLATE 3 - MINIMAL  (redesigned for 15+ subjects on one A4 page)
  // ═══════════════════════════════════════════════════════════════════════════
  pw.Widget _buildMinimalTemplate({
    required Student student,
    required String className,
    required String sectionName,
    required String schoolName,
    required String schoolAddress,
    required String schoolPhone,
    required String schoolEmail,
    required pw.ImageProvider? schoolLogo,
    required pw.ImageProvider? avatar,
    required List<ExamAssignment> subjects,
    String? signatoryName,
    pw.Font? signatureFont,
  }) {
    final half = (subjects.length / 2).ceil();
    final leftSubjects = subjects.take(half).toList();
    final rightSubjects = subjects.skip(half).toList();

    pw.Widget minSubjectTable(List<ExamAssignment> rows, int startIndex) {
      if (rows.isEmpty) return pw.SizedBox();
      return pw.Table(
        border: pw.TableBorder.all(color: PdfColors.black, width: 0.5),
        columnWidths: const {
          0: pw.FixedColumnWidth(22),
          1: pw.FlexColumnWidth(2.5),
          2: pw.FlexColumnWidth(2.2),
        },
        children: [
          pw.TableRow(
            decoration: const pw.BoxDecoration(color: PdfColors.grey800),
            children: [
              _tCell('SL', isHeader: true, centered: true, fontSize: 8.5),
              _tCell('Subject Name', isHeader: true, fontSize: 8.5),
              _tCell('Date (Day)', isHeader: true, fontSize: 8.5),
            ],
          ),
          ...rows.asMap().entries.map((e) {
            final idx = startIndex + e.key;
            final a = e.value;
            final bg = idx.isEven ? PdfColors.white : PdfColors.grey100;
            return pw.TableRow(
              decoration: pw.BoxDecoration(color: bg),
              children: [
                _tCell(
                  '${idx + 1}',
                  centered: true,
                  textColor: PdfColors.black,
                  fontSize: 8.5,
                ),
                _tCell(
                  a.subjectName,
                  textColor: PdfColors.black,
                  fontSize: 8.5,
                ),
                _tCell(
                  '${DateFormat('dd/MM/yy').format(a.date)} (${DateFormat('EEE').format(a.date)})',
                  textColor: PdfColors.black,
                  fontSize: 8.5,
                ),
              ],
            );
          }),
        ],
      );
    }

    return pw.Container(
      color: PdfColors.white,
      child: pw.Stack(
        children: [
          pw.Positioned.fill(
            child: pw.Container(
              margin: const pw.EdgeInsets.all(12),
              decoration: pw.BoxDecoration(
                border: pw.Border.all(color: PdfColors.black, width: 2),
              ),
            ),
          ),
          pw.Positioned.fill(
            child: pw.Container(
              margin: const pw.EdgeInsets.all(16),
              decoration: pw.BoxDecoration(
                border: pw.Border.all(color: PdfColors.black, width: 0.5),
              ),
            ),
          ),

          pw.Padding(
            padding: const pw.EdgeInsets.fromLTRB(28, 20, 28, 20),
            child: pw.Column(
              crossAxisAlignment: pw.CrossAxisAlignment.stretch,
              children: [
                // ── Letterhead ─────────────────────────────────────────────
                pw.Row(
                  crossAxisAlignment: pw.CrossAxisAlignment.center,
                  mainAxisAlignment: pw.MainAxisAlignment.center,
                  children: [
                    if (schoolLogo != null)
                      pw.Container(
                        width: 50,
                        height: 50,
                        margin: const pw.EdgeInsets.only(right: 15),
                        child: pw.Image(schoolLogo, fit: pw.BoxFit.contain),
                      ),
                    pw.Column(
                      crossAxisAlignment: pw.CrossAxisAlignment.center,
                      children: [
                        BanglaTextRenderer.cachedWidget(
                          schoolName.toUpperCase(),
                          textAlign: pw.TextAlign.center,
                          style: pw.TextStyle(
                            fontWeight: pw.FontWeight.bold,
                            fontSize: 16,
                            letterSpacing: 1.5,
                          ),
                        ),
                        pw.SizedBox(height: 3),
                        if (schoolAddress.isNotEmpty)
                          BanglaTextRenderer.cachedWidget(
                            schoolAddress,
                            textAlign: pw.TextAlign.center,
                            style: const pw.TextStyle(
                              fontSize: 9,
                              color: PdfColors.grey700,
                            ),
                          ),
                        if (schoolPhone.isNotEmpty ||
                            schoolEmail.isNotEmpty) ...[
                          pw.SizedBox(height: 2),
                          BanglaTextRenderer.cachedWidget(
                            [
                              if (schoolPhone.isNotEmpty) 'Ph: $schoolPhone',
                              if (schoolEmail.isNotEmpty) schoolEmail,
                            ].join('     '),
                            textAlign: pw.TextAlign.center,
                            style: const pw.TextStyle(
                              fontSize: 8.5,
                              color: PdfColors.grey600,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ],
                ),

                pw.SizedBox(height: 8),
                pw.Divider(thickness: 2, color: PdfColors.black),
                pw.Divider(thickness: 0.5, color: PdfColors.black),
                pw.SizedBox(height: 8),

                // ── Title Section (Column layout) ──────────────────────────────
                pw.Column(
                  crossAxisAlignment: pw.CrossAxisAlignment.center,
                  children: [
                    BanglaTextRenderer.cachedWidget(
                      widget.exam.name.toUpperCase(),
                      style: pw.TextStyle(
                        fontWeight: pw.FontWeight.bold,
                        fontSize: 13,
                        letterSpacing: 1.5,
                      ),
                    ),
                    if (widget.exam.startDate != null) ...[
                      pw.SizedBox(height: 4),
                      BanglaTextRenderer.cachedWidget(
                        '${DateFormat('dd MMM yyyy').format(widget.exam.startDate!)}  -  ${DateFormat('dd MMM yyyy').format(widget.exam.endDate ?? widget.exam.startDate!)}',
                        style: const pw.TextStyle(
                          fontSize: 9.5,
                          color: PdfColors.grey700,
                        ),
                      ),
                    ],
                    pw.SizedBox(height: 10),
                    BanglaTextRenderer.cachedWidget(
                      'ADMIT CARD',
                      style: pw.TextStyle(
                        fontWeight: pw.FontWeight.bold,
                        fontSize: 16,
                        letterSpacing: 6,
                      ),
                    ),
                  ],
                ),

                pw.SizedBox(height: 12),
                pw.Divider(thickness: 0.5, color: PdfColors.black),
                pw.SizedBox(height: 12),

                // ── Student info + photo ────────────────────────────────────
                pw.Row(
                  crossAxisAlignment: pw.CrossAxisAlignment.start,
                  children: [
                    pw.Container(
                      width: 80,
                      height: 100,
                      margin: const pw.EdgeInsets.only(right: 16),
                      decoration: pw.BoxDecoration(
                        border: pw.Border.all(color: PdfColors.black, width: 1),
                      ),
                      child: avatar != null
                          ? pw.Image(avatar, fit: pw.BoxFit.cover)
                          : pw.Center(
                              child: BanglaTextRenderer.cachedWidget(
                                'PHOTO',
                                style: pw.TextStyle(
                                  fontWeight: pw.FontWeight.bold,
                                  fontSize: 10,
                                  color: PdfColors.grey500,
                                ),
                              ),
                            ),
                    ),
                    pw.Expanded(
                      child: pw.Column(
                        crossAxisAlignment: pw.CrossAxisAlignment.start,
                        children: [
                          _minimalField(
                            'Name of Student',
                            student.user?.name ?? 'N/A',
                            big: true,
                          ),
                          pw.SizedBox(height: 6),
                          pw.Row(
                            children: [
                              pw.Expanded(
                                child: _minimalField(
                                  'Roll No.',
                                  student.rollId,
                                  big: true,
                                ),
                              ),
                              pw.SizedBox(width: 14),
                              pw.Expanded(
                                child: _minimalField(
                                  'Class / Section',
                                  '$className - $sectionName',
                                  big: true,
                                ),
                              ),
                            ],
                          ),
                          pw.SizedBox(height: 6),
                          pw.Row(
                            children: [
                              pw.Expanded(
                                child: _minimalField(
                                  'Guardian Contact',
                                  student.guardianContact.isNotEmpty
                                      ? student.guardianContact
                                      : (student.user?.phone ?? 'N/A'),
                                  big: true,
                                ),
                              ),
                              pw.SizedBox(width: 14),
                              pw.Expanded(
                                child: _minimalField(
                                  'Email',
                                  student.user?.email ?? 'N/A',
                                  big: true,
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ],
                ),

                pw.SizedBox(height: 12),
                pw.Divider(thickness: 0.5, color: PdfColors.black),
                pw.SizedBox(height: 8),

                if (_topInstruction.isNotEmpty) ...[
                  pw.Container(
                    width: double.infinity,
                    padding: const pw.EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 10,
                    ),
                    decoration: pw.BoxDecoration(
                      color: PdfColors.grey100,
                      border: pw.Border.all(color: PdfColors.grey400, width: 1),
                      borderRadius: const pw.BorderRadius.all(
                        pw.Radius.circular(4),
                      ),
                    ),
                    child: BanglaTextRenderer.cachedWidget(
                      _topInstruction,
                      textAlign: pw.TextAlign.center,
                      style: pw.TextStyle(
                        fontWeight: pw.FontWeight.bold,
                        fontSize: 10.5,
                        color: PdfColors.black,
                      ),
                    ),
                  ),
                  pw.SizedBox(height: 12),
                ],

                // ── Schedule ────────────────────────────────────────────────
                BanglaTextRenderer.cachedWidget(
                  'EXAMINATION SCHEDULE  (${subjects.length} Subject${subjects.length == 1 ? '' : 's'})',
                  style: pw.TextStyle(
                    fontWeight: pw.FontWeight.bold,
                    fontSize: 10,
                    letterSpacing: 0.5,
                  ),
                ),
                pw.SizedBox(height: 6),

                if (subjects.isEmpty)
                  pw.Container(
                    padding: const pw.EdgeInsets.all(12),
                    color: PdfColors.grey100,
                    child: BanglaTextRenderer.cachedWidget(
                      'No subjects scheduled.',
                      style: const pw.TextStyle(
                        fontSize: 10,
                        color: PdfColors.grey600,
                      ),
                      textAlign: pw.TextAlign.center,
                    ),
                  )
                else
                  pw.Row(
                    crossAxisAlignment: pw.CrossAxisAlignment.start,
                    children: [
                      pw.Expanded(child: minSubjectTable(leftSubjects, 0)),
                      pw.SizedBox(width: 10),
                      pw.Expanded(child: minSubjectTable(rightSubjects, half)),
                    ],
                  ),

                pw.Spacer(),

                // ── Instructions ────────────────────────────────────────────
                BanglaTextRenderer.cachedWidget(
                  'INSTRUCTIONS TO CANDIDATES:',
                  style: pw.TextStyle(
                    fontWeight: pw.FontWeight.bold,
                    fontSize: 9.5,
                    letterSpacing: 0.4,
                  ),
                ),
                pw.SizedBox(height: 6),
                pw.Table(
                  columnWidths: const {
                    0: pw.FixedColumnWidth(14),
                    1: pw.FlexColumnWidth(1),
                    2: pw.FixedColumnWidth(14),
                    3: pw.FlexColumnWidth(1),
                  },
                  children: List.generate((_instructions.length / 2).ceil(), (
                    row,
                  ) {
                    final left = row * 2;
                    final right = left + 1;
                    return pw.TableRow(
                      children: [
                        pw.Padding(
                          padding: const pw.EdgeInsets.only(bottom: 4),
                          child: BanglaTextRenderer.cachedWidget(
                            '${left + 1}.',
                            style: pw.TextStyle(
                              fontWeight: pw.FontWeight.bold,
                              fontSize: 8,
                            ),
                          ),
                        ),
                        pw.Padding(
                          padding: const pw.EdgeInsets.only(
                            bottom: 4,
                            right: 12,
                          ),
                          child: BanglaTextRenderer.cachedWidget(
                            _instructions[left],
                            style: const pw.TextStyle(fontSize: 8),
                          ),
                        ),
                        pw.Padding(
                          padding: const pw.EdgeInsets.only(bottom: 4),
                          child: BanglaTextRenderer.cachedWidget(
                            right < _instructions.length ? '${right + 1}.' : '',
                            style: pw.TextStyle(
                              fontWeight: pw.FontWeight.bold,
                              fontSize: 8,
                            ),
                          ),
                        ),
                        pw.Padding(
                          padding: const pw.EdgeInsets.only(bottom: 4),
                          child: BanglaTextRenderer.cachedWidget(
                            right < _instructions.length
                                ? _instructions[right]
                                : '',
                            style: const pw.TextStyle(fontSize: 8),
                          ),
                        ),
                      ],
                    );
                  }),
                ),

                pw.SizedBox(height: 10),
                pw.Divider(thickness: 0.5, color: PdfColors.black),

                // ── Signatures ──────────────────────────────────────────────
                pw.Row(
                  mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                  crossAxisAlignment: pw.CrossAxisAlignment.end,
                  children: [
                    _minimalSigBlock("Student's Signature"),

                    _minimalSigBlock(
                      "Principal's Signature",
                      signatoryName: signatoryName,
                      signatureFont: signatureFont,
                    ),
                  ],
                ),

                pw.SizedBox(height: 4),
                pw.Divider(thickness: 0.5),
                pw.SizedBox(height: 2),
                pw.Center(
                  child: BanglaTextRenderer.cachedWidget(
                    'Computer-generated by $schoolName. Issued on ${DateFormat('dd MMMM yyyy').format(DateTime.now())}.',
                    textAlign: pw.TextAlign.center,
                    style: const pw.TextStyle(
                      fontSize: 6.5,
                      color: PdfColors.grey500,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // ═══════════════════════════════════════════════════════════════════════════
  // TEMPLATE 5 - HALF PAGE (2 cards per A4 page)
  // ═══════════════════════════════════════════════════════════════════════════

  static String _formatHalfPageTime(String? raw) {
    if (raw == null || raw.isEmpty) return '';
    final dt = DateTime.tryParse(raw);
    if (dt != null) return DateFormat('h:mm a').format(dt);
    return raw;
  }

  static void _sortAssignmentsByTime(List<ExamAssignment> items) {
    items.sort((a, b) {
      if (a.startTime == null && b.startTime == null) return 0;
      if (a.startTime == null) return 1;
      if (b.startTime == null) return -1;

      final dtA = DateTime.tryParse(a.startTime!);
      final dtB = DateTime.tryParse(b.startTime!);

      if (dtA != null && dtB != null) {
        return dtA.compareTo(dtB);
      }
      return a.startTime!.compareTo(b.startTime!);
    });
  }

  static String _formatHalfPageSubjectLines(List<ExamAssignment> items) {
    return items
        .map((a) {
          final start = _formatHalfPageTime(a.startTime);
          return start.isNotEmpty ? '${a.subjectName} ($start)' : a.subjectName;
        })
        .join('\n');
  }

  pw.Widget _buildHalfPageCard({
    required Student student,
    required String className,
    required String sectionName,
    required String schoolName,
    required String schoolAddress,
    required String schoolPhone,
    required pw.ImageProvider? schoolLogo,
    required pw.ImageProvider? avatar,
    required List<ExamAssignment> subjects,
    required String instruction,
    String? signatoryName,
    pw.Font? signatureFont,
  }) {
    const primary = PdfColors.indigo700;
    const accent = PdfColors.amber700;
    const light = PdfColors.indigo50;

    // ── Group subjects by date (date-keyed, preserving sort order) ──────
    final Map<String, List<ExamAssignment>> groupedByDate = {};
    for (final a in subjects) {
      final key = DateFormat('yyyy-MM-dd').format(a.date);
      groupedByDate.putIfAbsent(key, () => []).add(a);
    }

    // Sort subjects within each day by start time
    for (final key in groupedByDate.keys) {
      _sortAssignmentsByTime(groupedByDate[key]!);
    }

    final dateKeys = groupedByDate.keys.toList();

    // ── Build the schedule table ──────────────────────────────────────────
    // 4-column layout: Date | Subject(Time) | Date | Subject(Time)
    // Two date-groups per table row. Cells: pw.Padding → pw.Text only.
    pw.Widget scheduleTable() {
      // Helper: build "SubjectName (start time)\n..." for a list of assignments
      String subjectLines(List<ExamAssignment> items) =>
          _formatHalfPageSubjectLines(items);

      if (subjects.isEmpty) {
        return pw.Padding(
          padding: const pw.EdgeInsets.symmetric(vertical: 6),
          child: BanglaTextRenderer.cachedWidget(
            'No subjects scheduled.',
            style: const pw.TextStyle(fontSize: 9, color: PdfColors.grey600),
          ),
        );
      }

      // Header — 4 columns
      final headerRow = pw.TableRow(
        decoration: const pw.BoxDecoration(color: primary),
        children: [
          _tCell('Date', isHeader: true, fontSize: 7.5),
          _tCell('Subject (Time)', isHeader: true, fontSize: 7.5),
          _tCell('Date', isHeader: true, fontSize: 7.5),
          _tCell('Subject (Time)', isHeader: true, fontSize: 7.5),
        ],
      );

      // Pair up dates: row i shows dateKeys[2i] and dateKeys[2i+1]
      const cellPad = pw.EdgeInsets.fromLTRB(5, 5, 4, 5);

      final dataRows = <pw.TableRow>[];
      for (var i = 0; i < dateKeys.length; i += 2) {
        final bg = (i ~/ 2).isEven ? PdfColors.white : light;

        // ── Left pair ──────────────────────────────────────────────────────
        final key1 = dateKeys[i];
        final items1 = groupedByDate[key1]!;
        final date1 = items1.first.date;
        final dateText1 =
            '${DateFormat('dd MMM').format(date1)}\n(${DateFormat('EEEE').format(date1)})';
        final subjects1 = subjectLines(items1);

        // ── Right pair (may not exist for odd count) ───────────────────────
        final hasRight = i + 1 < dateKeys.length;
        final dateText2 = hasRight
            ? () {
                final d = groupedByDate[dateKeys[i + 1]]!.first.date;
                return '${DateFormat('dd MMM').format(d)}\n(${DateFormat('EEEE').format(d)})';
              }()
            : '';
        final subjects2 = hasRight
            ? subjectLines(groupedByDate[dateKeys[i + 1]]!)
            : '';

        dataRows.add(
          pw.TableRow(
            decoration: pw.BoxDecoration(color: bg),
            children: [
              pw.Padding(
                padding: cellPad,
                child: BanglaTextRenderer.cachedWidget(
                  dateText1,
                  style: pw.TextStyle(
                    fontSize: 7.5,
                    fontWeight: pw.FontWeight.bold,
                    color: primary,
                  ),
                ),
              ),
              pw.Padding(
                padding: cellPad,
                child: BanglaTextRenderer.cachedWidget(
                  subjects1,
                  style: const pw.TextStyle(
                    fontSize: 7.5,
                    color: PdfColors.grey900,
                  ),
                ),
              ),
              pw.Padding(
                padding: cellPad,
                child: BanglaTextRenderer.cachedWidget(
                  dateText2,
                  style: pw.TextStyle(
                    fontSize: 7.5,
                    fontWeight: pw.FontWeight.bold,
                    color: primary,
                  ),
                ),
              ),
              pw.Padding(
                padding: cellPad,
                child: BanglaTextRenderer.cachedWidget(
                  subjects2,
                  style: const pw.TextStyle(
                    fontSize: 7.5,
                    color: PdfColors.grey900,
                  ),
                ),
              ),
            ],
          ),
        );
      }

      return pw.Table(
        border: pw.TableBorder.all(color: PdfColors.grey300, width: 0.5),
        columnWidths: const {
          0: pw.FlexColumnWidth(1.0), // date 1
          1: pw.FlexColumnWidth(1.6), // subject 1
          2: pw.FlexColumnWidth(1.0), // date 2
          3: pw.FlexColumnWidth(1.6), // subject 2
        },
        children: [headerRow, ...dataRows],
      );
    }

    // ── School Info Header (letterhead at top of each card) ─────────────
    pw.Widget schoolHeader = pw.Container(
      padding: const pw.EdgeInsets.symmetric(horizontal: 8, vertical: 10),
      decoration: pw.BoxDecoration(
        color: primary,
        borderRadius: const pw.BorderRadius.only(
          topLeft: pw.Radius.circular(10),
          topRight: pw.Radius.circular(10),
        ),
      ),
      child: pw.Row(
        crossAxisAlignment: pw.CrossAxisAlignment.center,
        children: [
          if (schoolLogo != null) ...[
            pw.Container(
              width: 42,
              height: 42,
              decoration: pw.BoxDecoration(
                shape: pw.BoxShape.circle,
                color: PdfColors.white,
                border: pw.Border.all(color: accent, width: 1.5),
                image: pw.DecorationImage(
                  image: schoolLogo,
                  fit: pw.BoxFit.contain,
                ),
              ),
            ),
            pw.SizedBox(width: 10),
          ],
          pw.Expanded(
            child: pw.Column(
              crossAxisAlignment: pw.CrossAxisAlignment.center,
              children: [
                BanglaTextRenderer.cachedWidget(
                  schoolName.toUpperCase(),
                  textAlign: pw.TextAlign.center,
                  style: pw.TextStyle(
                    color: PdfColors.white,
                    fontWeight: pw.FontWeight.bold,
                    fontSize: 13,
                    letterSpacing: 0.8,
                  ),
                ),
                if (schoolAddress.isNotEmpty) ...[
                  pw.SizedBox(height: 2),
                  BanglaTextRenderer.cachedWidget(
                    schoolAddress,
                    textAlign: pw.TextAlign.center,
                    maxLines: 1,
                    style: const pw.TextStyle(
                      color: PdfColors.indigo100,
                      fontSize: 8,
                    ),
                  ),
                ],
                if (schoolPhone.isNotEmpty) ...[
                  pw.SizedBox(height: 1),
                  BanglaTextRenderer.cachedWidget(
                    'Ph: $schoolPhone',
                    textAlign: pw.TextAlign.center,
                    style: const pw.TextStyle(
                      color: PdfColors.indigo200,
                      fontSize: 7.5,
                    ),
                  ),
                ],
              ],
            ),
          ),
          // Mirror logo space so text stays centered
          if (schoolLogo != null) pw.SizedBox(width: 52),
        ],
      ),
    );

    return pw.Container(
      margin: const pw.EdgeInsets.only(bottom: 10),
      decoration: pw.BoxDecoration(
        color: PdfColors.white,
        borderRadius: const pw.BorderRadius.all(pw.Radius.circular(10)),
        border: pw.Border.all(color: primary, width: 2),
      ),
      child: pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.stretch,
        children: [
          // ── 1. School header banner ────────────────────────────────────
          schoolHeader,

          pw.SizedBox(height: 10),

          // ── 2. Student photo + info + exam info ────────────────────────
          pw.Container(
            margin: const pw.EdgeInsets.symmetric(horizontal: 14),
            child: pw.Row(
              crossAxisAlignment: pw.CrossAxisAlignment.start,
              children: [
                // Photo
                pw.Container(
                  width: 48,
                  height: 60,
                  decoration: pw.BoxDecoration(
                    color: light,
                    borderRadius: const pw.BorderRadius.all(
                      pw.Radius.circular(5),
                    ),
                    border: pw.Border.all(color: PdfColors.grey400),
                  ),
                  child: avatar != null
                      ? pw.ClipRRect(
                          horizontalRadius: 4,
                          verticalRadius: 4,
                          child: pw.Image(avatar, fit: pw.BoxFit.cover),
                        )
                      : pw.Center(
                          child: BanglaTextRenderer.cachedWidget(
                            student.user?.name.isNotEmpty == true
                                ? student.user!.name[0].toUpperCase()
                                : '?',
                            style: pw.TextStyle(
                              fontSize: 18,
                              fontWeight: pw.FontWeight.bold,
                              color: primary,
                            ),
                          ),
                        ),
                ),
                pw.SizedBox(width: 10),

                // Student info text block
                pw.Column(
                  crossAxisAlignment: pw.CrossAxisAlignment.start,
                  children: [
                    BanglaTextRenderer.cachedWidget(
                      student.user?.name ?? 'N/A',
                      style: pw.TextStyle(
                        fontSize: 11,
                        fontWeight: pw.FontWeight.bold,
                        color: primary,
                      ),
                    ),
                    pw.SizedBox(height: 2),
                    BanglaTextRenderer.cachedWidget(
                      'Ph: ${student.guardianContact.isNotEmpty ? student.guardianContact : (student.user?.phone ?? 'N/A')}',
                      style: const pw.TextStyle(
                        fontSize: 8,
                        color: PdfColors.grey700,
                      ),
                    ),
                    pw.SizedBox(height: 5),
                    pw.Row(
                      children: [
                        _classicField(
                          'Roll No.',
                          student.rollId,
                          primary: primary,
                        ),
                        pw.SizedBox(width: 16),
                        _classicField(
                          'Class',
                          '$className - $sectionName',
                          primary: primary,
                        ),
                      ],
                    ),
                  ],
                ),

                pw.Spacer(),

                // Vertical divider
                pw.Container(
                  width: 1,
                  height: 60,
                  color: PdfColors.grey300,
                  margin: const pw.EdgeInsets.symmetric(horizontal: 10),
                ),

                // Exam info panel
                pw.Container(
                  width: 165,
                  padding: const pw.EdgeInsets.all(6),
                  decoration: pw.BoxDecoration(
                    color: PdfColors.indigo50,
                    borderRadius: const pw.BorderRadius.all(
                      pw.Radius.circular(6),
                    ),
                    border: pw.Border.all(color: primary, width: 0.5),
                  ),
                  child: pw.Column(
                    crossAxisAlignment: pw.CrossAxisAlignment.center,
                    mainAxisAlignment: pw.MainAxisAlignment.center,
                    children: [
                      pw.Container(
                        width: double.infinity,
                        padding: const pw.EdgeInsets.symmetric(vertical: 3),
                        decoration: const pw.BoxDecoration(
                          color: primary,
                          borderRadius: pw.BorderRadius.all(
                            pw.Radius.circular(3),
                          ),
                        ),
                        child: BanglaTextRenderer.cachedWidget(
                          'ADMIT CARD',
                          textAlign: pw.TextAlign.center,
                          style: pw.TextStyle(
                            color: PdfColors.white,
                            fontWeight: pw.FontWeight.bold,
                            fontSize: 8,
                            letterSpacing: 1.5,
                          ),
                        ),
                      ),
                      pw.SizedBox(height: 5),
                      BanglaTextRenderer.cachedWidget(
                        widget.exam.name.toUpperCase(),
                        textAlign: pw.TextAlign.center,
                        maxLines: 2,
                        style: pw.TextStyle(
                          color: PdfColors.grey900,
                          fontWeight: pw.FontWeight.bold,
                          fontSize: 8.5,
                        ),
                      ),
                      if (widget.exam.startDate != null) ...[
                        pw.SizedBox(height: 4),
                        pw.Container(
                          padding: const pw.EdgeInsets.symmetric(
                            horizontal: 4,
                            vertical: 2,
                          ),
                          decoration: const pw.BoxDecoration(
                            color: PdfColors.white,
                            borderRadius: pw.BorderRadius.all(
                              pw.Radius.circular(3),
                            ),
                          ),
                          child: BanglaTextRenderer.cachedWidget(
                            '${DateFormat('dd MMM yy').format(widget.exam.startDate!)} - ${DateFormat('dd MMM yy').format(widget.exam.endDate ?? widget.exam.startDate!)}',
                            textAlign: pw.TextAlign.center,
                            style: pw.TextStyle(
                              fontSize: 6,
                              color: PdfColors.grey700,
                              fontWeight: pw.FontWeight.bold,
                            ),
                          ),
                        ),
                        pw.SizedBox(height: 4),
                        pw.FittedBox(
                          fit: pw.BoxFit.scaleDown,
                          child: BanglaTextRenderer.cachedWidget(
                            'Morning: 9:00 AM - 12:00 PM | Evening: 2:30 PM - 4:30 PM',
                            textAlign: pw.TextAlign.center,
                            style: const pw.TextStyle(
                              fontSize: 5.5,
                              color: PdfColors.grey700,
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          ),

          // ── 4. Schedule heading ────────────────────────────────────────
          pw.Row(
            children: [
              pw.SizedBox(width: 14),
              BanglaTextRenderer.cachedWidget(
                'EXAMINATION SCHEDULE',
                style: pw.TextStyle(
                  fontWeight: pw.FontWeight.bold,
                  fontSize: 9,
                  color: primary,
                  letterSpacing: 0.8,
                ),
              ),
            ],
          ),
          pw.SizedBox(height: 4),

          // ── 5. Date-grouped schedule table ────────────────────────────
          // pw.Table needs pw.Expanded inside pw.Row to resolve column widths.
          // This matches the pattern used by all working templates.
          pw.Row(
            children: [
              pw.SizedBox(width: 14),
              pw.Expanded(child: scheduleTable()),
              pw.SizedBox(width: 14),
            ],
          ),

          pw.Spacer(),

          // ── 6. Signatures ──────────────────────────────────────────────
          pw.Container(
            margin: const pw.EdgeInsets.fromLTRB(14, 0, 14, 12),
            child: pw.Row(
              mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
              crossAxisAlignment: pw.CrossAxisAlignment.end,
              children: [
                _sigBlock('Student Signature', primary),
                _sigBlock(
                  'Principal Signature',
                  primary,
                  signatoryName: signatoryName,
                  signatureFont: signatureFont,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // ═══════════════════════════════════════════════════════════════════════════
  // TEMPLATE 4 - COMPACT  (no exam schedule · 6 cards per A4 page)
  // ═══════════════════════════════════════════════════════════════════════════
  pw.Widget _buildCompactCard({
    required Student student,
    required String className,
    required String sectionName,
    required String schoolName,
    required pw.ImageProvider? schoolLogo,
    required pw.ImageProvider? avatar,
    required List<ExamAssignment> subjects,
    required String instruction,
    String? signatoryName,
    pw.Font? signatureFont,
  }) {
    const primary = PdfColor.fromInt(0xFF00695C); // teal 800
    const accent = PdfColor.fromInt(0xFFFFA000); // amber 700
    const bgLight = PdfColor.fromInt(0xFFE0F2F1); // teal 50

    pw.Widget _minCompactSubjectTable(
      List<ExamAssignment> rows,
      PdfColor primaryColor,
    ) {
      if (rows.isEmpty) return pw.SizedBox();
      return pw.Table(
        border: pw.TableBorder.all(color: PdfColors.grey400, width: 0.5),
        columnWidths: const {
          0: pw.FlexColumnWidth(2),
          1: pw.FlexColumnWidth(1.2),
        },
        children: [
          pw.TableRow(
            decoration: pw.BoxDecoration(color: primaryColor),
            children: [
              pw.Padding(
                padding: const pw.EdgeInsets.all(2),
                child: BanglaTextRenderer.cachedWidget(
                  'Subject',
                  style: pw.TextStyle(
                    color: PdfColors.white,
                    fontSize: 5,
                    fontWeight: pw.FontWeight.bold,
                  ),
                ),
              ),
              pw.Padding(
                padding: const pw.EdgeInsets.all(2),
                child: BanglaTextRenderer.cachedWidget(
                  'Date',
                  style: pw.TextStyle(
                    color: PdfColors.white,
                    fontSize: 5,
                    fontWeight: pw.FontWeight.bold,
                  ),
                ),
              ),
            ],
          ),
          ...rows.map((a) {
            return pw.TableRow(
              children: [
                pw.Padding(
                  padding: const pw.EdgeInsets.all(2),
                  child: BanglaTextRenderer.cachedWidget(
                    a.subjectName,
                    style: pw.TextStyle(fontSize: 5, color: primaryColor),
                    maxLines: 1,
                  ),
                ),
                pw.Padding(
                  padding: const pw.EdgeInsets.all(2),
                  child: BanglaTextRenderer.cachedWidget(
                    DateFormat('dd/MM').format(a.date),
                    style: const pw.TextStyle(
                      fontSize: 5,
                      color: PdfColors.grey700,
                    ),
                  ),
                ),
              ],
            );
          }),
        ],
      );
    }

    return pw.Container(
      decoration: pw.BoxDecoration(
        color: PdfColors.white,
        borderRadius: const pw.BorderRadius.all(pw.Radius.circular(7)),
        border: pw.Border.all(color: primary, width: 1.2),
      ),
      child: pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.stretch,
        children: [
          // ── Header bar ────────────────────────────────────────────────
          pw.Container(
            padding: const pw.EdgeInsets.symmetric(horizontal: 8, vertical: 6),
            decoration: const pw.BoxDecoration(
              color: primary,
              borderRadius: pw.BorderRadius.only(
                topLeft: pw.Radius.circular(6),
                topRight: pw.Radius.circular(6),
              ),
            ),
            child: pw.Row(
              children: [
                if (schoolLogo != null)
                  pw.Container(
                    width: 22,
                    height: 22,
                    margin: const pw.EdgeInsets.only(right: 7),
                    decoration: pw.BoxDecoration(
                      shape: pw.BoxShape.circle,
                      color: PdfColors.white,
                      image: pw.DecorationImage(
                        image: schoolLogo,
                        fit: pw.BoxFit.contain,
                      ),
                    ),
                  ),
                pw.Expanded(
                  child: pw.Column(
                    crossAxisAlignment: pw.CrossAxisAlignment.start,
                    children: [
                      BanglaTextRenderer.cachedWidget(
                        schoolName.toUpperCase(),
                        style: pw.TextStyle(
                          color: PdfColors.white,
                          fontWeight: pw.FontWeight.bold,
                          fontSize: 7,
                        ),
                        maxLines: 1,
                      ),
                      BanglaTextRenderer.cachedWidget(
                        'ADMIT CARD',
                        style: const pw.TextStyle(
                          color: PdfColors.teal100,
                          fontSize: 6,
                          letterSpacing: 1.2,
                        ),
                      ),
                    ],
                  ),
                ),
                pw.Container(
                  padding: const pw.EdgeInsets.symmetric(
                    horizontal: 5,
                    vertical: 2,
                  ),
                  decoration: pw.BoxDecoration(
                    color: accent,
                    borderRadius: const pw.BorderRadius.all(
                      pw.Radius.circular(3),
                    ),
                  ),
                  child: BanglaTextRenderer.cachedWidget(
                    widget.exam.name,
                    style: pw.TextStyle(
                      fontSize: 5.5,
                      fontWeight: pw.FontWeight.bold,
                      color: PdfColors.black,
                    ),
                    maxLines: 2,
                  ),
                ),
              ],
            ),
          ),

          // ── Body (Photo & Info) ──────────────────────────────────────
          pw.Padding(
            padding: const pw.EdgeInsets.all(8),
            child: pw.Row(
              crossAxisAlignment: pw.CrossAxisAlignment.center,
              children: [
                // Photo
                pw.Container(
                  width: 46,
                  height: 56,
                  margin: const pw.EdgeInsets.only(right: 9),
                  decoration: pw.BoxDecoration(
                    border: pw.Border.all(color: primary, width: 1),
                    borderRadius: const pw.BorderRadius.all(
                      pw.Radius.circular(4),
                    ),
                    color: bgLight,
                  ),
                  child: avatar != null
                      ? pw.ClipRRect(
                          horizontalRadius: 3,
                          verticalRadius: 3,
                          child: pw.Image(avatar, fit: pw.BoxFit.cover),
                        )
                      : pw.Center(
                          child: BanglaTextRenderer.cachedWidget(
                            student.user?.name.isNotEmpty == true
                                ? student.user!.name[0].toUpperCase()
                                : '?',
                            style: pw.TextStyle(
                              fontSize: 18,
                              fontWeight: pw.FontWeight.bold,
                              color: primary,
                            ),
                          ),
                        ),
                ),
                // Student info
                pw.Expanded(
                  child: pw.Column(
                    crossAxisAlignment: pw.CrossAxisAlignment.start,
                    mainAxisAlignment: pw.MainAxisAlignment.center,
                    children: [
                      BanglaTextRenderer.cachedWidget(
                        student.user?.name ?? 'N/A',
                        style: pw.TextStyle(
                          fontWeight: pw.FontWeight.bold,
                          fontSize: 8.5,
                          color: primary,
                        ),
                        maxLines: 1,
                      ),
                      pw.SizedBox(height: 4),
                      _cRow('Roll No.', student.rollId, primary),
                      _cRow('Class', '$className - $sectionName', primary),
                      if (widget.exam.startDate != null)
                        _cRow(
                          'Period',
                          '${DateFormat('dd/MM/yy').format(widget.exam.startDate!)} - '
                              '${DateFormat('dd/MM/yy').format(widget.exam.endDate ?? widget.exam.startDate!)}',
                          primary,
                        ),
                      if (student.guardianContact.isNotEmpty)
                        _cRow('Contact', student.guardianContact, primary),
                    ],
                  ),
                ),
              ],
            ),
          ),

          // ── Instruction & Schedule ───────────────────────────────────
          pw.Expanded(
            child: pw.Padding(
              padding: const pw.EdgeInsets.symmetric(horizontal: 8),
              child: pw.Column(
                crossAxisAlignment: pw.CrossAxisAlignment.stretch,
                children: [
                  if (instruction.isNotEmpty) ...[
                    pw.Container(
                      width: double.infinity,
                      padding: const pw.EdgeInsets.all(3),
                      margin: const pw.EdgeInsets.only(bottom: 6),
                      decoration: pw.BoxDecoration(
                        color: PdfColors.amber50,
                        border: pw.Border.all(color: accent, width: 0.5),
                        borderRadius: const pw.BorderRadius.all(
                          pw.Radius.circular(3),
                        ),
                      ),
                      child: BanglaTextRenderer.cachedWidget(
                        instruction,
                        textAlign: pw.TextAlign.center,
                        style: pw.TextStyle(
                          fontWeight: pw.FontWeight.bold,
                          fontSize: 5.5,
                          color: primary,
                        ),
                      ),
                    ),
                  ],
                  if (subjects.isNotEmpty)
                    pw.Expanded(
                      child: pw.Row(
                        crossAxisAlignment: pw.CrossAxisAlignment.start,
                        children: [
                          pw.Expanded(
                            child: _minCompactSubjectTable(
                              subjects
                                  .take((subjects.length / 2).ceil())
                                  .toList(),
                              primary,
                            ),
                          ),
                          pw.SizedBox(width: 4),
                          pw.Expanded(
                            child: _minCompactSubjectTable(
                              subjects
                                  .skip((subjects.length / 2).ceil())
                                  .toList(),
                              primary,
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
          ),

          // ── Signature footer ──────────────────────────────────────────
          pw.Container(
            padding: const pw.EdgeInsets.symmetric(horizontal: 10, vertical: 5),
            decoration: const pw.BoxDecoration(
              color: bgLight,
              borderRadius: pw.BorderRadius.only(
                bottomLeft: pw.Radius.circular(6),
                bottomRight: pw.Radius.circular(6),
              ),
            ),
            child: pw.Row(
              mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
              children: [
                pw.Column(
                  crossAxisAlignment: pw.CrossAxisAlignment.start,
                  children: [
                    pw.Container(
                      width: 72,
                      child: pw.Divider(
                        color: PdfColors.grey500,
                        thickness: 0.5,
                      ),
                    ),
                    BanglaTextRenderer.cachedWidget(
                      "Student",
                      style: const pw.TextStyle(
                        fontSize: 6,
                        color: PdfColors.grey700,
                      ),
                    ),
                  ],
                ),
                pw.Column(
                  crossAxisAlignment: pw.CrossAxisAlignment.end,
                  children: [
                    pw.Container(
                      height: 20, // signature space
                      alignment: pw.Alignment.bottomRight,
                      child: (signatoryName != null && signatureFont != null)
                          ? BanglaTextRenderer.cachedWidget(
                              signatoryName,
                              style: pw.TextStyle(
                                font: signatureFont,
                                fontSize: 14,
                                color: PdfColors.black,
                              ),
                            )
                          : pw.SizedBox(),
                    ),
                    pw.Container(
                      width: 72,
                      child: pw.Divider(
                        color: PdfColors.grey500,
                        thickness: 0.5,
                      ),
                    ),
                    BanglaTextRenderer.cachedWidget(
                      "Principal",
                      style: const pw.TextStyle(
                        fontSize: 6,
                        color: PdfColors.grey700,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // ───────────────────────────────────────────────────────────────────────────
  // Shared PDF helper widgets
  // ───────────────────────────────────────────────────────────────────────────

  /// Classic: labeled field with bottom underline
  pw.Widget _classicField(
    String label,
    String value, {
    required PdfColor primary,
    bool big = false,
  }) {
    return pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.start,
      children: [
        BanglaTextRenderer.cachedWidget(
          label.toUpperCase(),
          style: pw.TextStyle(
            fontSize: 7,
            color: PdfColors.grey500,
            fontWeight: pw.FontWeight.bold,
            letterSpacing: 0.5,
          ),
        ),
        pw.SizedBox(height: 2),
        BanglaTextRenderer.cachedWidget(
          value,
          style: pw.TextStyle(
            fontSize: big ? 12 : 9.5,
            fontWeight: pw.FontWeight.bold,
            color: PdfColors.black,
          ),
          maxLines: 1,
        ),
        pw.Container(height: 0.5, color: PdfColors.grey300),
      ],
    );
  }

  /// Minimal: simple label-value row with dotted underline
  pw.Widget _minimalField(String label, String value, {bool big = false}) {
    return pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.start,
      children: [
        BanglaTextRenderer.cachedWidget(
          label,
          style: const pw.TextStyle(fontSize: 7, color: PdfColors.grey600),
        ),
        pw.SizedBox(height: 1),
        BanglaTextRenderer.cachedWidget(
          value,
          style: pw.TextStyle(
            fontSize: big ? 11 : 9,
            fontWeight: pw.FontWeight.bold,
          ),
        ),
        pw.Divider(color: PdfColors.grey400, thickness: 0.5),
      ],
    );
  }

  /// Modern: icon + label + value chip
  pw.Widget _modernChip(
    IconData icon,
    String label,
    String value,
    PdfColor color, {
    bool big = false,
    bool whiteText = false,
  }) {
    final bgColor = whiteText
        ? const PdfColor(1, 1, 1, 0.1)
        : PdfColor(color.red, color.green, color.blue, 0.08);
    final borderColor = whiteText
        ? const PdfColor(1, 1, 1, 0.3)
        : PdfColor(color.red, color.green, color.blue, 0.3);
    final labelColor = whiteText ? PdfColors.white : color;
    final valueColor = whiteText ? PdfColors.white : PdfColors.black;

    return pw.Container(
      padding: pw.EdgeInsets.symmetric(
        horizontal: big ? 12 : 8,
        vertical: big ? 6 : 4,
      ),
      decoration: pw.BoxDecoration(
        color: bgColor,
        border: pw.Border.all(color: borderColor, width: 0.5),
        borderRadius: const pw.BorderRadius.all(pw.Radius.circular(20)),
      ),
      child: pw.Row(
        mainAxisSize: pw.MainAxisSize.min,
        children: [
          pw.Column(
            crossAxisAlignment: pw.CrossAxisAlignment.start,
            children: [
              BanglaTextRenderer.cachedWidget(
                label.toUpperCase(),
                style: pw.TextStyle(
                  fontSize: big ? 7.5 : 5.5,
                  color: PdfColors.black,
                  fontWeight: pw.FontWeight.bold,
                  letterSpacing: 0.5,
                ),
              ),
              pw.SizedBox(height: 1),
              BanglaTextRenderer.cachedWidget(
                value,
                style: pw.TextStyle(
                  fontSize: big ? 11 : 8,
                  fontWeight: pw.FontWeight.bold,
                  color: PdfColors.black,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  /// Table cell used by Classic and Minimal schedule tables
  pw.Widget _tCell(
    String text, {
    bool isHeader = false,
    bool centered = false,
    PdfColor textColor = PdfColors.white,
    double fontSize = 8.5,
  }) {
    return pw.Padding(
      padding: const pw.EdgeInsets.symmetric(horizontal: 5, vertical: 3),
      child: BanglaTextRenderer.cachedWidget(
        text,
        textAlign: centered ? pw.TextAlign.center : pw.TextAlign.left,
        style: pw.TextStyle(
          fontSize: fontSize,
          fontWeight: isHeader ? pw.FontWeight.bold : pw.FontWeight.normal,
          color: isHeader ? textColor : PdfColors.black,
        ),
      ),
    );
  }

  /// Compact row helper
  pw.Widget _cRow(String label, String value, PdfColor accent) {
    return pw.Padding(
      padding: const pw.EdgeInsets.only(bottom: 2.5),
      child: pw.Row(
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: [
          BanglaTextRenderer.cachedWidget(
            '$label: ',
            style: pw.TextStyle(
              fontWeight: pw.FontWeight.bold,
              fontSize: 7,
              color: accent,
            ),
          ),
          pw.Expanded(
            child: BanglaTextRenderer.cachedWidget(
              value,
              style: const pw.TextStyle(fontSize: 7, color: PdfColors.black),
              maxLines: 1,
            ),
          ),
        ],
      ),
    );
  }

  /// Signature block used by Classic and Modern
  pw.Widget _sigBlock(
    String label,
    PdfColor lineColor, {
    String? signatoryName,
    pw.Font? signatureFont,
  }) {
    return pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.center,
      children: [
        pw.Container(
          width: 120,
          height: 30, // reserved space for signature
          alignment: pw.Alignment.bottomCenter,
          child: (signatoryName != null && signatureFont != null)
              ? pw.FittedBox(
                  fit: pw.BoxFit.scaleDown,
                  child: BanglaTextRenderer.cachedWidget(
                    signatoryName,
                    maxLines: 1,
                    style: pw.TextStyle(
                      font: signatureFont,
                      fontSize: 20,
                      color: PdfColors.black,
                    ),
                  ),
                )
              : pw.SizedBox(),
        ),
        pw.Container(
          width: 120,
          child: pw.Divider(color: lineColor, thickness: 0.8),
        ),
        pw.SizedBox(height: 4),
        BanglaTextRenderer.cachedWidget(
          label,
          style: const pw.TextStyle(fontSize: 9, color: PdfColors.grey700),
          textAlign: pw.TextAlign.center,
        ),
      ],
    );
  }

  /// Signature block for Minimal template
  pw.Widget _minimalSigBlock(
    String label, {
    String? signatoryName,
    pw.Font? signatureFont,
  }) {
    return pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.center,
      children: [
        pw.Container(
          width: 130,
          height: 30, // reserved space for signature
          alignment: pw.Alignment.bottomCenter,
          child: (signatoryName != null && signatureFont != null)
              ? BanglaTextRenderer.cachedWidget(
                  signatoryName,
                  style: pw.TextStyle(
                    font: signatureFont,
                    fontSize: 20,
                    color: PdfColors.black,
                  ),
                )
              : pw.SizedBox(),
        ),
        pw.Container(
          width: 130,
          child: pw.Divider(color: PdfColors.black, thickness: 0.8),
        ),
        pw.SizedBox(height: 2),
        BanglaTextRenderer.cachedWidget(
          label,
          style: const pw.TextStyle(fontSize: 9, color: PdfColors.grey700),
        ),
      ],
    );
  }

  static const List<String> _instructions = [
    'This admit card must be presented at the exam hall.',
    'Report 30 minutes before the scheduled start time.',
    'Mobile phones & electronic devices are prohibited.',
    'No candidate will be admitted after the exam begins.',
    'The card is non-transferable; carry a photo ID.',
    'Maintain silence and discipline throughout the exam.',
  ];

  // ───────────────────────────────────────────────────────────────────────────
  // Flutter UI
  // ───────────────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final allClasses = context.watch<ClassSetupNotifier>().classes;
    final allSections = context.watch<SectionSetupNotifier>().sections;

    // ── Build class list: setup notifier + exam assignments as fallback ──────
    final uniqueClasses = <String, String>{};
    for (final c in allClasses) {
      uniqueClasses[c.id] = c.name;
    }
    // Seed from exam assignments so classes always show even before setup loads
    for (final a in widget.exam.assignments) {
      if (!uniqueClasses.containsKey(a.classId) && a.className.isNotEmpty) {
        uniqueClasses[a.classId] = a.className;
      }
    }

    // ── Build section list for the selected class ────────────────────────────
    final uniqueSections = <String, String>{};
    if (_selectedClassId != null) {
      for (final s in allSections) {
        if (s.classId == _selectedClassId) uniqueSections[s.id] = s.name;
      }
      // Seed from exam assignments for this class
      for (final a in widget.exam.assignments) {
        if (a.classId == _selectedClassId &&
            a.sectionId != null &&
            a.sectionName != null &&
            !uniqueSections.containsKey(a.sectionId)) {
          uniqueSections[a.sectionId!] = a.sectionName!;
        }
      }
    }

    return Scaffold(
      backgroundColor: Colors.grey.shade100,
      appBar: AppBar(
        title: Text(
          'Admit Card - ${widget.exam.name}',
          style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
        ),
        backgroundColor: AppColors.primaryAdmin,
        foregroundColor: Colors.white,
        elevation: 0,
        actions: [
          IconButton(
            icon: Icon(_showConfig ? Icons.expand_less : Icons.expand_more),
            tooltip: 'Toggle Configuration',
            onPressed: () {
              setState(() {
                _showConfig = !_showConfig;
              });
            },
          ),
          IconButton(
            icon: const Icon(Icons.print_outlined),
            tooltip: 'Print',
            onPressed: _pdfBytes == null
                ? null
                : () async {
                    await Printing.layoutPdf(onLayout: (_) async => _pdfBytes!);
                  },
          ),
          IconButton(
            icon: const Icon(Icons.share_outlined),
            tooltip: 'Share',
            onPressed: _pdfBytes == null
                ? null
                : () async {
                    await Printing.sharePdf(
                      bytes: _pdfBytes!,
                      filename:
                          'admit_card_${widget.exam.name.replaceAll(' ', '_')}.pdf',
                    );
                  },
          ),
        ],
      ),
      body: Column(
        children: [
          if (_showConfig) ...[
            _buildTemplateSelector(),
            _buildFilters(uniqueClasses, uniqueSections),
            _buildInstructionInput(),
          ],
          Expanded(child: _buildPreviewArea()),
        ],
      ),
    );
  }

  // ── Template selector ─────────────────────────────────────────────────────
  Widget _buildTemplateSelector() {
    return Container(
      color: Colors.white,
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            flex: 5,
            child: _buildDropdown<AdmitCardTemplate>(
              label: 'Choose Template',
              value: _selectedTemplate,
              items: AdmitCardTemplate.values.map((t) {
                return DropdownMenuItem<AdmitCardTemplate>(
                  value: t,
                  child: Row(
                    children: [
                      Icon(t.icon, size: 16, color: t.accentColor),
                      const SizedBox(width: 8),
                      Text(
                        t.label.replaceAll('\n', ' '),
                        style: const TextStyle(fontSize: 13),
                      ),
                    ],
                  ),
                );
              }).toList(),
              onChanged: (val) {
                if (val != null && val != _selectedTemplate) {
                  setState(() => _selectedTemplate = val);
                  _generatePdf();
                }
              },
            ),
          ),
          const SizedBox(width: 16),
          Expanded(
            flex: 4,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Students',
                  style: TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.bold,
                    color: AppColors.primaryAdmin,
                  ),
                ),
                const SizedBox(height: 3),
                SizedBox(
                  width: double.infinity,
                  child: ElevatedButton.icon(
                    onPressed: _allFetchedStudents.isEmpty
                        ? null
                        : _showExcludeStudentsDialog,
                    icon: const Icon(Icons.playlist_remove_rounded, size: 16),
                    label: const Text('Select'),
                    style: ElevatedButton.styleFrom(
                      elevation: 0,
                      backgroundColor: AppColors.primaryAdmin.withValues(alpha: 0.1),
                      foregroundColor: AppColors.primaryAdmin,
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(8),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // ── Class / section filters ────────────────────────────────────────────────
  Widget _buildFilters(
    Map<String, String> uniqueClasses,
    Map<String, String> uniqueSections,
  ) {
    // Ensure the current value is valid for the dropdown or fall back to null
    final classDropdownValue = uniqueClasses.containsKey(_selectedClassId)
        ? _selectedClassId
        : null;
    final sectionDropdownValue = uniqueSections.containsKey(_selectedSectionId)
        ? _selectedSectionId
        : null;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      decoration: BoxDecoration(
        color: AppColors.primaryAdmin.withValues(alpha: 0.04),
        border: Border(bottom: BorderSide(color: Colors.grey.shade200)),
      ),
      child: Row(
        children: [
          const Icon(
            Icons.filter_list,
            size: 16,
            color: AppColors.primaryAdmin,
          ),
          const SizedBox(width: 8),

          // ── Class dropdown ──────────────────────────────────────────────
          Expanded(
            child: _buildDropdown<String?>(
              label: 'Class',
              value: classDropdownValue,
              items: [
                DropdownMenuItem<String?>(
                  value: null,
                  child: Text(AppLocalizations.of(context)!.selectClass),
                ),
                ...uniqueClasses.entries.map(
                  (e) => DropdownMenuItem<String?>(
                    value: e.key,
                    child: Text(e.value),
                  ),
                ),
              ],
              onChanged: (val) {
                if (val != _selectedClassId) {
                  setState(() {
                    _selectedClassId = val;
                    _selectedSectionId = null;
                  });
                  if (val != null) _fetchStudents();
                }
              },
            ),
          ),

          // ── Section dropdown (only when sections exist for the class) ───
          if (uniqueSections.isNotEmpty) ...[
            const SizedBox(width: 12),
            Expanded(
              child: _buildDropdown<String?>(
                label: 'Section',
                value: sectionDropdownValue,
                items: [
                  DropdownMenuItem<String?>(
                    value: null,
                    child: Text(AppLocalizations.of(context)!.allSections),
                  ),
                  ...uniqueSections.entries.map(
                    (e) => DropdownMenuItem<String?>(
                      value: e.key,
                      child: Text(e.value),
                    ),
                  ),
                ],
                onChanged: (val) {
                  if (val != _selectedSectionId) {
                    setState(() => _selectedSectionId = val);
                    _fetchStudents();
                  }
                },
              ),
            ),
          ],

          const SizedBox(width: 12),

          // ── Student count badge ─────────────────────────────────────────
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            decoration: BoxDecoration(
              color: AppColors.primaryAdmin.withValues(alpha: 0.1),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Text(
              '${_currentStudents.length} Student${_currentStudents.length == 1 ? '' : 's'}',
              style: const TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.bold,
                color: AppColors.primaryAdmin,
              ),
            ),
          ),
        ],
      ),
    );
  }

  // ── Top Instruction Input ──────────────────────────────────────────────────
  Widget _buildInstructionInput() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      color: Colors.white,
      child: TextField(
        controller: _instructionController,
        decoration: InputDecoration(
          labelText: 'Top Instruction (Optional)',
          hintText: 'e.g. Please bring your ID card...',
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 12,
            vertical: 12,
          ),
          isDense: true,
          suffixIcon: IconButton(
            icon: const Icon(
              Icons.check_circle_outline,
              color: AppColors.primaryAdmin,
            ),
            onPressed: () {
              if (_topInstruction != _instructionController.text) {
                setState(() => _topInstruction = _instructionController.text);
                _generatePdf();
              }
            },
          ),
        ),
        onSubmitted: (value) {
          if (_topInstruction != value) {
            setState(() => _topInstruction = value);
            _generatePdf();
          }
        },
      ),
    );
  }

  // ── Exclude Students Dialog ────────────────────────────────────────────────
  void _showExcludeStudentsDialog() {
    if (_allFetchedStudents.isEmpty) return;

    showDialog(
      context: context,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setStateDialog) {
            return AlertDialog(
              title: const Text(
                'Include / Exclude Students',
                style: TextStyle(fontSize: 16),
              ),
              content: Container(
                width: 400,
                height: MediaQuery.of(context).size.height * 0.6,
                child: ListView.builder(
                  shrinkWrap: false,
                  itemCount: _allFetchedStudents.length,
                  itemBuilder: (context, index) {
                    final student = _allFetchedStudents[index];
                    final isExcluded = _excludedStudentIds.contains(
                      student.userId,
                    );
                    return CheckboxListTile(
                      value: !isExcluded,
                      dense: true,
                      title: Text(
                        student.user?.name ?? 'Unknown',
                        style: const TextStyle(fontSize: 14),
                      ),
                      subtitle: Text(
                        'Roll: ${student.rollId}',
                        style: const TextStyle(fontSize: 12),
                      ),
                      onChanged: (val) {
                        setStateDialog(() {
                          if (val == true) {
                            _excludedStudentIds.remove(student.userId);
                          } else {
                            _excludedStudentIds.add(student.userId);
                          }
                        });
                      },
                    );
                  },
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(ctx),
                  child: Text(AppLocalizations.of(context)!.cancel),
                ),
                ElevatedButton(
                  onPressed: () {
                    Navigator.pop(ctx);
                    setState(() {
                      _currentStudents = _allFetchedStudents
                          .where((s) => !_excludedStudentIds.contains(s.userId))
                          .toList();
                    });
                    _generatePdf();
                  },
                  child: Text(AppLocalizations.of(context)!.apply),
                ),
              ],
            );
          },
        );
      },
    );
  }

  Widget _buildDropdown<T>({
    required String label,
    required T? value,
    required List<DropdownMenuItem<T>> items,
    required ValueChanged<T?> onChanged,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: const TextStyle(
            fontSize: 10,
            fontWeight: FontWeight.bold,
            color: AppColors.primaryAdmin,
          ),
        ),
        const SizedBox(height: 3),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 10,vertical: 15),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(
              color: AppColors.primaryAdmin.withValues(alpha: 0.3),
            ),
          ),
          child: DropdownButtonHideUnderline(
            child: DropdownButton<T>(
              value: value,
              items: items,
              onChanged: onChanged,
              isExpanded: true,
              isDense: true,
              icon: const Icon(
                Icons.keyboard_arrow_down,
                color: AppColors.primaryAdmin,
                size: 20,
              ),
            ),
          ),
        ),
      ],
    );
  }

  // ── PDF preview ───────────────────────────────────────────────────────────
  Widget _buildPreviewArea() {
    if (_isLoading) {
      return Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const CircularProgressIndicator(),
            const SizedBox(height: 16),
            Text(
              'Generating admit cards…',
              style: TextStyle(color: Colors.grey.shade600),
            ),
          ],
        ),
      );
    }
    if (_errorMsg != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24.0),
          child: Text(
            'Error generating PDF:\n$_errorMsg',
            style: const TextStyle(color: Colors.red),
            textAlign: TextAlign.center,
          ),
        ),
      );
    }
    if (_pdfBytes == null || _currentStudents.isEmpty) {
      return Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              Icons.person_off_outlined,
              size: 64,
              color: Colors.grey.shade300,
            ),
            const SizedBox(height: 16),
            Text(
              'No students found for the selected class / section.',
              style: TextStyle(color: Colors.grey.shade500, fontSize: 14),
            ),
          ],
        ),
      );
    }
    return pdfx.PdfViewPinch(controller: _pdfController!);
  }
}
