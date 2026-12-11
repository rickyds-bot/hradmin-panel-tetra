import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'sticky_header_table.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:mobile_absensi/features/core/utils/app_logger.dart';

class WebPemberitahuanPage extends StatefulWidget {
  const WebPemberitahuanPage({super.key});

  @override
  State<WebPemberitahuanPage> createState() => _WebPemberitahuanPageState();
}

class _WebPemberitahuanPageState extends State<WebPemberitahuanPage> {
  List<dynamic> _announcementsList = [];
  bool _isLoading = true;

  @override
  void initState() {
    super.initState();
    _fetchAnnouncements();
  }

  Future<void> _fetchAnnouncements() async {
    setState(() => _isLoading = true);
    try {
      final data = await Supabase.instance.client
          .from('announcements')
          .select()
          .order('created_at', ascending: false);

      setState(() {
        _announcementsList = data;
      });
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Gagal mengambil data: $e',
              style: GoogleFonts.plusJakartaSans(fontSize: 13),
            ),
            backgroundColor: Colors.red,
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  // --- Fungsi Tambahan: Toggle Status Aktif ---
  Future<void> _toggleActiveStatus(
      Map<String, dynamic> item, bool newValue) async {
    // 1. Update UI secara lokal terlebih dahulu agar terasa responsif
    setState(() {
      final index = _announcementsList
          .indexWhere((element) => element['id'] == item['id']);
      if (index != -1) {
        _announcementsList[index]['is_active'] = newValue;
      }
    });

    try {
      // 2. Update data ke Supabase
      await Supabase.instance.client
          .from('announcements')
          .update({'is_active': newValue}).eq('id', item['id']);

      String statusStr = newValue ? 'mengaktifkan' : 'menonaktifkan';
      await AppLogger.log(
        activity: 'Berhasil $statusStr pengumuman: "${item['title']}"',
        module: 'Pemberitahuan',
      );
    } catch (e) {
      // 3. Jika gagal, kembalikan status seperti semula
      setState(() {
        final index = _announcementsList
            .indexWhere((element) => element['id'] == item['id']);
        if (index != -1) {
          _announcementsList[index]['is_active'] = !newValue;
        }
      });
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Gagal mengubah status: $e',
              style: GoogleFonts.plusJakartaSans(fontSize: 13),
            ),
            backgroundColor: Colors.red,
          ),
        );
      }
    }
  }

  Future<void> _deleteAnnouncement(Map<String, dynamic> item) async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(
          'Konfirmasi Hapus',
          style: GoogleFonts.plusJakartaSans(
            fontSize: 16,
            fontWeight: FontWeight.bold,
          ),
        ),
        content: Text(
          'Yakin ingin menghapus pengumuman "${item['title'] ?? 'Tanpa Judul'}"?',
          style: GoogleFonts.plusJakartaSans(fontSize: 14),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(
              'Batal',
              style: GoogleFonts.plusJakartaSans(fontSize: 13),
            ),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: Colors.red,
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(
              'Hapus',
              style: GoogleFonts.plusJakartaSans(fontSize: 13),
            ),
          ),
        ],
      ),
    );

    if (confirm == true) {
      try {
        await Supabase.instance.client
            .from('announcements')
            .delete()
            .eq('id', item['id']);

        await AppLogger.log(
          activity: 'Menghapus pengumuman: "${item['title']}"',
          module: 'Pemberitahuan',
        );

        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                'Pengumuman berhasil dihapus',
                style: GoogleFonts.plusJakartaSans(fontSize: 13),
              ),
            ),
          );
          _fetchAnnouncements();
        }
      } catch (e) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                'Gagal menghapus: $e',
                style: GoogleFonts.plusJakartaSans(fontSize: 13),
              ),
              backgroundColor: Colors.red,
            ),
          );
        }
      }
    }
  }

  String _formatDate(String? dateStr) {
    if (dateStr == null || dateStr.isEmpty) return '-';
    try {
      final dt = DateTime.parse(dateStr).toLocal();
      return '${dt.day.toString().padLeft(2, '0')}-${dt.month.toString().padLeft(2, '0')}-${dt.year} ${dt.hour.toString().padLeft(2, '0')}:${dt.minute.toString().padLeft(2, '0')}';
    } catch (_) {
      return dateStr;
    }
  }

  Color _getPriorityColor(String? priority) {
    switch (priority?.toLowerCase()) {
      case 'penting':
        return Colors.orange;
      case 'darurat':
        return Colors.red;
      case 'info':
      default:
        return Colors.blue;
    }
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.all(32.0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                'Kelola Pengumuman',
                style: GoogleFonts.plusJakartaSans(
                  fontSize: 16,
                  fontWeight: FontWeight.bold,
                  color: const Color(0xFF1E293B),
                ),
              ),
              ElevatedButton.icon(
                style: ElevatedButton.styleFrom(
                  backgroundColor: Colors.blue,
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 14,
                  ),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(8),
                  ),
                ),
                onPressed: () {
                  showDialog(
                    context: context,
                    barrierDismissible: false,
                    builder: (context) =>
                        AddAnnouncementDialog(onSuccess: _fetchAnnouncements),
                  );
                },
                icon: const Icon(Icons.campaign_outlined, size: 18),
                label: Text(
                  'Buat Pengumuman',
                  style: GoogleFonts.plusJakartaSans(fontSize: 13),
                ),
              ),
            ],
          ),
          const SizedBox(height: 24),
          Expanded(
            child: Card(
              elevation: 0,
              color: Colors.white,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
                side: BorderSide(color: Colors.grey[200]!),
              ),
              child: _isLoading
                  ? const Center(child: CircularProgressIndicator())
                  : _announcementsList.isEmpty
                      ? Center(
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Icon(
                                Icons.notifications_off_outlined,
                                size: 48,
                                color: Colors.grey[400],
                              ),
                              const SizedBox(height: 12),
                              Text(
                                'Belum ada data pengumuman.',
                                style: GoogleFonts.plusJakartaSans(
                                  fontSize: 13,
                                  color: Colors.grey[600],
                                ),
                              ),
                            ],
                          ),
                        )
                      : SingleChildScrollView(
                          scrollDirection: Axis.horizontal,
                          child: StickyHeaderTable(
                            table: DataTable(
                              showCheckboxColumn: false,
                              headingRowColor: WidgetStateProperty.all(
                                Colors.grey[50],
                              ),
                              dataRowMaxHeight: 65,
                              headingTextStyle: GoogleFonts.plusJakartaSans(
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                                color: Colors.black87,
                              ),
                              dataTextStyle: GoogleFonts.plusJakartaSans(
                                fontSize: 13,
                                color: Colors.black87,
                              ),
                              columns: const [
                                DataColumn(label: Text('No')),
                                DataColumn(label: Text('Judul')),
                                DataColumn(label: Text('Isi Pemberitahuan')),
                                DataColumn(label: Text('Prioritas')),
                                DataColumn(label: Text('Status Aktif')),
                                DataColumn(label: Text('Waktu Dibuat')),
                                DataColumn(label: Text('Action')),
                              ],
                              rows: List<DataRow>.generate(
                                _announcementsList.length,
                                (index) {
                                  final item = _announcementsList[index];
                                  final bool isActive =
                                      item['is_active'] ?? true;
                                  final String priority =
                                      item['priority'] ?? 'info';

                                  return DataRow(
                                    cells: [
                                      DataCell(Text('${index + 1}')),
                                      DataCell(
                                        Text(
                                          item['title'] ?? '-',
                                          style: const TextStyle(
                                            fontWeight: FontWeight.bold,
                                          ),
                                        ),
                                      ),
                                      DataCell(
                                        SizedBox(
                                          width: 250,
                                          child: Text(
                                            _plainText(item['content']),
                                            maxLines: 2,
                                            overflow: TextOverflow.ellipsis,
                                          ),
                                        ),
                                      ),
                                      DataCell(
                                        Container(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 8,
                                            vertical: 4,
                                          ),
                                          decoration: BoxDecoration(
                                            color: _getPriorityColor(
                                              priority,
                                            ).withOpacity(0.1),
                                            borderRadius:
                                                BorderRadius.circular(4),
                                          ),
                                          child: Text(
                                            priority.toUpperCase(),
                                            style: TextStyle(
                                              color:
                                                  _getPriorityColor(priority),
                                              fontSize: 11,
                                              fontWeight: FontWeight.bold,
                                            ),
                                          ),
                                        ),
                                      ),
                                      DataCell(
                                        Switch(
                                          value: isActive,
                                          activeColor: Colors.blue,
                                          onChanged: (bool value) {
                                            _toggleActiveStatus(item, value);
                                          },
                                        ),
                                      ),
                                      DataCell(
                                        Text(_formatDate(item['created_at'])),
                                      ),
                                      DataCell(
                                        Row(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            // --- TAMBAHAN TOMBOL EDIT ---
                                            IconButton(
                                              icon: const Icon(
                                                Icons.edit_outlined,
                                                color: Colors.blue,
                                                size: 20,
                                              ),
                                              tooltip: 'Edit Pengumuman',
                                              onPressed: () {
                                                showDialog(
                                                  context: context,
                                                  barrierDismissible: false,
                                                  builder: (context) =>
                                                      AddAnnouncementDialog(
                                                    announcementData: item,
                                                    onSuccess:
                                                        _fetchAnnouncements,
                                                  ),
                                                );
                                              },
                                            ),
                                            IconButton(
                                              icon: const Icon(
                                                Icons.delete_outline,
                                                color: Colors.red,
                                                size: 20,
                                              ),
                                              tooltip: 'Hapus Pengumuman',
                                              onPressed: () =>
                                                  _deleteAnnouncement(item),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ],
                                  );
                                },
                              ),
                            ),
                          ),
                        ),
            ),
          ),
        ],
      ),
    );
  }
}

Color _priorityColor(String? p) {
  switch (p?.toLowerCase()) {
    case 'penting':
      return Colors.orange;
    case 'darurat':
      return Colors.red;
    default:
      return Colors.blue;
  }
}

/// Hilangkan tag format (<b>, <i>, <u>) untuk tampilan ringkas di tabel.
String _plainText(String? s) {
  if (s == null || s.isEmpty) return '-';
  return s.replaceAll(RegExp(r'<[^>]*>'), '').replaceAll('\n', ' ').trim();
}

class AddAnnouncementDialog extends StatefulWidget {
  final Map<String, dynamic>? announcementData; // data untuk mode edit
  final VoidCallback onSuccess;

  const AddAnnouncementDialog(
      {super.key, this.announcementData, required this.onSuccess});

  @override
  State<AddAnnouncementDialog> createState() => _AddAnnouncementDialogState();
}

class _AddAnnouncementDialogState extends State<AddAnnouncementDialog> {
  final _formKey = GlobalKey<FormState>();
  final _titleCtrl = TextEditingController();
  final _contentCtrl = TextEditingController();
  final _contentFocus = FocusNode();

  bool _isSaving = false;
  bool _preview = false; // false = mode tulis, true = pratinjau
  String _priority = 'info';
  bool _isActive = true;
  final List<String> _priorityList = ['info', 'penting', 'darurat'];

  static const int _maxContent = 2000;

  @override
  void initState() {
    super.initState();
    final d = widget.announcementData;
    if (d != null) {
      _titleCtrl.text = d['title'] ?? '';
      _contentCtrl.text = d['content'] ?? '';
      _priority = d['priority'] ?? 'info';
      _isActive = d['is_active'] ?? true;
    }
    _contentFocus.addListener(() {
      if (mounted) setState(() {}); // update warna border editor saat fokus
    });
  }

  @override
  void dispose() {
    _titleCtrl.dispose();
    _contentCtrl.dispose();
    _contentFocus.dispose();
    super.dispose();
  }

  // ---------------------------------------------------------------------------
  // LOGIKA FORMAT TEKS
  // ---------------------------------------------------------------------------

  TextSelection get _safeSelection {
    final sel = _contentCtrl.selection;
    if (!sel.isValid) {
      return TextSelection.collapsed(offset: _contentCtrl.text.length);
    }
    return sel;
  }

  /// Bungkus teks terpilih dengan tag. Jika sudah terbungkus -> dilepas (toggle).
  /// Tanpa seleksi, tag disisipkan di posisi kursor (bukan di akhir teks).
  void _toggleWrap(String open, String close) {
    final text = _contentCtrl.text;
    final sel = _safeSelection;
    final start = sel.start;
    final end = sel.end;
    final selected = text.substring(start, end);

    final wrappedOutside = start >= open.length &&
        end + close.length <= text.length &&
        text.substring(start - open.length, start) == open &&
        text.substring(end, end + close.length) == close;

    final wrappedInside = selected.length >= open.length + close.length &&
        selected.startsWith(open) &&
        selected.endsWith(close);

    if (wrappedOutside) {
      _contentCtrl.value = TextEditingValue(
        text: text.replaceRange(
            start - open.length, end + close.length, selected),
        selection: TextSelection(
          baseOffset: start - open.length,
          extentOffset: start - open.length + selected.length,
        ),
      );
    } else if (wrappedInside) {
      final inner =
          selected.substring(open.length, selected.length - close.length);
      _contentCtrl.value = TextEditingValue(
        text: text.replaceRange(start, end, inner),
        selection: TextSelection(
            baseOffset: start, extentOffset: start + inner.length),
      );
    } else {
      _contentCtrl.value = TextEditingValue(
        text: text.replaceRange(start, end, '$open$selected$close'),
        selection: selected.isEmpty
            ? TextSelection.collapsed(offset: start + open.length)
            : TextSelection(
                baseOffset: start + open.length,
                extentOffset: start + open.length + selected.length,
              ),
      );
    }
    _contentFocus.requestFocus();
  }

  /// Daftar poin ("• ") atau bernomor ("1. ") untuk baris yang terpilih. Toggle.
  void _toggleList({required bool ordered}) {
    final text = _contentCtrl.text;
    final sel = _safeSelection;

    final lineStart =
        sel.start == 0 ? 0 : text.lastIndexOf('\n', sel.start - 1) + 1;
    int lineEnd = text.indexOf('\n', sel.end);
    if (lineEnd == -1) lineEnd = text.length;

    final lines = text.substring(lineStart, lineEnd).split('\n');
    final bulletRe = RegExp(r'^(• |\d+\. )');
    final allListed = lines.every((l) => bulletRe.hasMatch(l));

    final result = <String>[];
    for (int i = 0; i < lines.length; i++) {
      if (allListed) {
        result.add(lines[i].replaceFirst(bulletRe, ''));
      } else {
        final clean = lines[i].replaceFirst(bulletRe, '');
        result.add(ordered ? '${i + 1}. $clean' : '• $clean');
      }
    }
    final replaced = result.join('\n');

    _contentCtrl.value = TextEditingValue(
      text: text.replaceRange(lineStart, lineEnd, replaced),
      selection: TextSelection(
        baseOffset: lineStart,
        extentOffset: lineStart + replaced.length,
      ),
    );
    _contentFocus.requestFocus();
  }

  /// Hapus semua tag <b>, <i>, <u> dari seleksi (atau seluruh teks bila tidak ada seleksi).
  void _clearFormat() {
    final text = _contentCtrl.text;
    final sel = _safeSelection;
    final tagRe = RegExp(r'</?(b|i|u)>', caseSensitive: false);

    if (sel.isCollapsed) {
      _contentCtrl.value = TextEditingValue(
        text: text.replaceAll(tagRe, ''),
        selection: const TextSelection.collapsed(offset: 0),
      );
    } else {
      final cleaned = text.substring(sel.start, sel.end).replaceAll(tagRe, '');
      _contentCtrl.value = TextEditingValue(
        text: text.replaceRange(sel.start, sel.end, cleaned),
        selection: TextSelection(
          baseOffset: sel.start,
          extentOffset: sel.start + cleaned.length,
        ),
      );
    }
    _contentFocus.requestFocus();
  }

  /// Ubah teks bertag menjadi TextSpan untuk pratinjau.
  InlineSpan _buildPreview(String text, TextStyle base) {
    final spans = <InlineSpan>[];
    bool b = false, i = false, u = false;
    final re = RegExp(r'</?(b|i|u)>', caseSensitive: false);
    int last = 0;

    TextStyle current() => base.copyWith(
          fontWeight: b ? FontWeight.bold : null,
          fontStyle: i ? FontStyle.italic : null,
          decoration: u ? TextDecoration.underline : null,
        );

    for (final m in re.allMatches(text)) {
      if (m.start > last) {
        spans.add(
            TextSpan(text: text.substring(last, m.start), style: current()));
      }
      final closing = m.group(0)!.startsWith('</');
      switch (m.group(1)!.toLowerCase()) {
        case 'b':
          b = !closing;
          break;
        case 'i':
          i = !closing;
          break;
        case 'u':
          u = !closing;
          break;
      }
      last = m.end;
    }
    if (last < text.length) {
      spans.add(TextSpan(text: text.substring(last), style: current()));
    }
    return TextSpan(children: spans);
  }

  // ---------------------------------------------------------------------------
  // SIMPAN
  // ---------------------------------------------------------------------------

  Future<void> _saveAnnouncement() async {
    if (!_formKey.currentState!.validate()) {
      // Jika error ada di konten dan sedang pratinjau, kembali ke mode tulis
      if (_preview) setState(() => _preview = false);
      return;
    }
    setState(() => _isSaving = true);
    try {
      final payload = {
        'title': _titleCtrl.text.trim(),
        'content': _contentCtrl.text.trim(),
        'priority': _priority,
        'is_active': _isActive,
      };

      if (widget.announcementData == null) {
        await Supabase.instance.client.from('announcements').insert(payload);
        await AppLogger.log(
          activity: 'Membuat pengumuman baru: "${_titleCtrl.text}"',
          module: 'Pemberitahuan',
        );
      } else {
        await Supabase.instance.client
            .from('announcements')
            .update(payload)
            .eq('id', widget.announcementData!['id']);
        await AppLogger.log(
          activity: 'Memperbarui pengumuman: "${_titleCtrl.text}"',
          module: 'Pemberitahuan',
        );
      }

      if (mounted) {
        Navigator.of(context).pop();
        widget.onSuccess();
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              widget.announcementData == null
                  ? 'Pengumuman berhasil dibuat!'
                  : 'Pengumuman berhasil diperbarui!',
              style: GoogleFonts.plusJakartaSans(fontSize: 13),
            ),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Gagal menyimpan: $e'),
            backgroundColor: Colors.red,
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _isSaving = false);
    }
  }

  // ---------------------------------------------------------------------------
  // WIDGET BANTU
  // ---------------------------------------------------------------------------

  InputDecoration _fieldDecoration(String label) {
    return InputDecoration(
      labelText: label,
      labelStyle:
          GoogleFonts.plusJakartaSans(color: Colors.black54, fontSize: 13),
      filled: true,
      fillColor: Colors.grey[50],
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
        borderSide: BorderSide(color: Colors.grey[300]!),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
        borderSide: BorderSide(color: Colors.grey[300]!),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
        borderSide: const BorderSide(color: Colors.blue, width: 1.5),
      ),
    );
  }

  Widget _toolButton(IconData icon, String tooltip, VoidCallback onTap) {
    return Tooltip(
      message: tooltip,
      child: InkWell(
        borderRadius: BorderRadius.circular(6),
        onTap: _preview ? null : onTap,
        child: Padding(
          padding: const EdgeInsets.all(6),
          child: Icon(
            icon,
            size: 19,
            color: _preview ? Colors.grey[400] : Colors.grey[800],
          ),
        ),
      ),
    );
  }

  Widget _toolDivider() => Container(
        width: 1,
        height: 18,
        margin: const EdgeInsets.symmetric(horizontal: 6),
        color: Colors.grey[300],
      );

  Widget _modeTab(String label, IconData icon, bool previewMode) {
    final selected = _preview == previewMode;
    return InkWell(
      borderRadius: BorderRadius.circular(8),
      onTap: () => setState(() => _preview = previewMode),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: selected ? Colors.white : Colors.transparent,
          borderRadius: BorderRadius.circular(8),
          boxShadow: selected
              ? [
                  BoxShadow(
                    color: Colors.black.withOpacity(0.06),
                    blurRadius: 4,
                    offset: const Offset(0, 1),
                  ),
                ]
              : null,
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon,
                size: 15, color: selected ? Colors.blue : Colors.grey[600]),
            const SizedBox(width: 5),
            Text(
              label,
              style: GoogleFonts.plusJakartaSans(
                fontSize: 12,
                fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                color: selected ? Colors.blue : Colors.grey[700],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildEditor() {
    final focused = _contentFocus.hasFocus && !_preview;
    final baseStyle = GoogleFonts.plusJakartaSans(
      fontSize: 13,
      height: 1.5,
      color: Colors.black87,
    );

    return AnimatedContainer(
      duration: const Duration(milliseconds: 150),
      decoration: BoxDecoration(
        color: Colors.grey[50],
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: focused ? Colors.blue : Colors.grey[300]!,
          width: focused ? 1.5 : 1,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // ---- Toolbar ----
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
            decoration: BoxDecoration(
              color: Colors.grey[100],
              borderRadius:
                  const BorderRadius.vertical(top: Radius.circular(9)),
              border: Border(bottom: BorderSide(color: Colors.grey[300]!)),
            ),
            child: Row(
              children: [
                _toolButton(Icons.format_bold, 'Tebal (Ctrl+B)',
                    () => _toggleWrap('<b>', '</b>')),
                _toolButton(Icons.format_italic, 'Miring (Ctrl+I)',
                    () => _toggleWrap('<i>', '</i>')),
                _toolButton(Icons.format_underline, 'Garis bawah (Ctrl+U)',
                    () => _toggleWrap('<u>', '</u>')),
                _toolDivider(),
                _toolButton(Icons.format_list_bulleted, 'Daftar poin',
                    () => _toggleList(ordered: false)),
                _toolButton(Icons.format_list_numbered, 'Daftar bernomor',
                    () => _toggleList(ordered: true)),
                _toolDivider(),
                _toolButton(Icons.format_clear, 'Hapus format', _clearFormat),
                const Spacer(),
                Container(
                  padding: const EdgeInsets.all(3),
                  decoration: BoxDecoration(
                    color: Colors.grey[200],
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _modeTab('Tulis', Icons.edit_outlined, false),
                      _modeTab('Pratinjau', Icons.visibility_outlined, true),
                    ],
                  ),
                ),
              ],
            ),
          ),

          // ---- Area tulis (tetap hidup saat pratinjau agar validator jalan) ----
          Visibility(
            visible: !_preview,
            maintainState: true,
            child: CallbackShortcuts(
              bindings: {
                for (final mod in [true, false])
                  SingleActivator(LogicalKeyboardKey.keyB,
                      control: !mod,
                      meta: mod): () => _toggleWrap('<b>', '</b>'),
                for (final mod in [true, false])
                  SingleActivator(LogicalKeyboardKey.keyI,
                      control: !mod,
                      meta: mod): () => _toggleWrap('<i>', '</i>'),
                for (final mod in [true, false])
                  SingleActivator(LogicalKeyboardKey.keyU,
                      control: !mod,
                      meta: mod): () => _toggleWrap('<u>', '</u>'),
              },
              child: TextFormField(
                controller: _contentCtrl,
                focusNode: _contentFocus,
                minLines: 6,
                maxLines: 10,
                maxLength: _maxContent,
                buildCounter: (_,
                        {required currentLength,
                        required isFocused,
                        maxLength}) =>
                    null,
                style: baseStyle,
                decoration: InputDecoration(
                  hintText: 'Ketik isi pengumuman di sini...',
                  hintStyle: GoogleFonts.plusJakartaSans(
                    color: Colors.black45,
                    fontSize: 13,
                  ),
                  border: InputBorder.none,
                  enabledBorder: InputBorder.none,
                  focusedBorder: InputBorder.none,
                  errorBorder: InputBorder.none,
                  focusedErrorBorder: InputBorder.none,
                  filled: false,
                  contentPadding: const EdgeInsets.all(14),
                ),
                validator: (val) => val == null || val.trim().isEmpty
                    ? 'Isi pengumuman wajib diisi'
                    : null,
              ),
            ),
          ),

          // ---- Pratinjau ----
          if (_preview)
            ValueListenableBuilder<TextEditingValue>(
              valueListenable: _contentCtrl,
              builder: (context, value, _) {
                return Container(
                  constraints: const BoxConstraints(minHeight: 150),
                  padding: const EdgeInsets.all(14),
                  alignment: Alignment.topLeft,
                  child: value.text.trim().isEmpty
                      ? Text(
                          'Belum ada isi untuk dipratinjau.',
                          style: baseStyle.copyWith(color: Colors.black45),
                        )
                      : Text.rich(_buildPreview(value.text, baseStyle)),
                );
              },
            ),

          // ---- Footer editor ----
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            decoration: BoxDecoration(
              border: Border(top: BorderSide(color: Colors.grey[200]!)),
            ),
            child: Row(
              children: [
                Icon(Icons.keyboard_outlined,
                    size: 14, color: Colors.grey[500]),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    'Blok teks lalu pilih format, atau Ctrl+B / I / U',
                    style: GoogleFonts.plusJakartaSans(
                      fontSize: 11,
                      color: Colors.grey[600],
                    ),
                  ),
                ),
                ValueListenableBuilder<TextEditingValue>(
                  valueListenable: _contentCtrl,
                  builder: (context, value, _) => Text(
                    '${value.text.length}/$_maxContent',
                    style: GoogleFonts.plusJakartaSans(
                      fontSize: 11,
                      color: value.text.length > _maxContent * 0.9
                          ? Colors.red
                          : Colors.grey[600],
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

  Widget _buildPrioritySelector() {
    IconData iconFor(String p) {
      switch (p) {
        case 'penting':
          return Icons.priority_high_rounded;
        case 'darurat':
          return Icons.warning_amber_rounded;
        default:
          return Icons.info_outline_rounded;
      }
    }

    return Row(
      children: _priorityList.map((p) {
        final selected = _priority == p;
        final color = _priorityColor(p);
        return Padding(
          padding: const EdgeInsets.only(right: 10),
          child: InkWell(
            borderRadius: BorderRadius.circular(20),
            onTap: () => setState(() => _priority = p),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 150),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
              decoration: BoxDecoration(
                color: selected ? color.withOpacity(0.12) : Colors.white,
                borderRadius: BorderRadius.circular(20),
                border: Border.all(
                  color: selected ? color : Colors.grey[300]!,
                  width: selected ? 1.5 : 1,
                ),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(iconFor(p),
                      size: 16, color: selected ? color : Colors.grey[500]),
                  const SizedBox(width: 6),
                  Text(
                    p.toUpperCase(),
                    style: GoogleFonts.plusJakartaSans(
                      fontSize: 12,
                      fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                      color: selected ? color : Colors.grey[700],
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      }).toList(),
    );
  }

  Widget _label(String text) => Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Text(
          text,
          style: GoogleFonts.plusJakartaSans(
            fontSize: 12,
            fontWeight: FontWeight.w600,
            color: Colors.grey[700],
          ),
        ),
      );

  // ---------------------------------------------------------------------------
  // BUILD
  // ---------------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final bool isEdit = widget.announcementData != null;
    final Color accent = isEdit ? Colors.orange : Colors.blue;

    return Dialog(
      backgroundColor: Colors.white,
      surfaceTintColor: Colors.transparent,
      insetPadding: const EdgeInsets.all(24),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 660),
        child: Form(
          key: _formKey,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // ---- Header ----
              Padding(
                padding: const EdgeInsets.fromLTRB(28, 24, 20, 16),
                child: Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: accent.withOpacity(0.1),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Icon(
                        isEdit ? Icons.edit_note : Icons.campaign,
                        color: accent,
                        size: 24,
                      ),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Text(
                        isEdit ? 'Edit Pengumuman' : 'Buat Pengumuman Baru',
                        style: GoogleFonts.plusJakartaSans(
                          fontSize: 18,
                          fontWeight: FontWeight.bold,
                          color: const Color(0xFF1E293B),
                        ),
                      ),
                    ),
                    IconButton(
                      tooltip: 'Tutup',
                      icon: const Icon(Icons.close, size: 20),
                      onPressed:
                          _isSaving ? null : () => Navigator.of(context).pop(),
                    ),
                  ],
                ),
              ),
              const Divider(height: 1),

              // ---- Isi form (scrollable) ----
              Flexible(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(28, 20, 28, 20),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      TextFormField(
                        controller: _titleCtrl,
                        maxLength: 100,
                        textInputAction: TextInputAction.next,
                        style: GoogleFonts.plusJakartaSans(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                        ),
                        decoration: _fieldDecoration('Judul Pengumuman'),
                        validator: (val) => val == null || val.trim().isEmpty
                            ? 'Judul wajib diisi'
                            : null,
                      ),
                      const SizedBox(height: 8),
                      _label('Isi Pengumuman'),
                      _buildEditor(),
                      const SizedBox(height: 20),
                      _label('Prioritas'),
                      _buildPrioritySelector(),
                      const SizedBox(height: 20),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 10,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.grey[50],
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: Colors.grey[300]!),
                        ),
                        child: Row(
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    'Status Aktif',
                                    style: GoogleFonts.plusJakartaSans(
                                      fontWeight: FontWeight.w600,
                                      fontSize: 13,
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    'Pengumuman aktif akan tampil di aplikasi karyawan',
                                    style: GoogleFonts.plusJakartaSans(
                                      fontSize: 12,
                                      color: Colors.grey[600],
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            Switch(
                              value: _isActive,
                              activeColor: Colors.blue,
                              onChanged: (val) =>
                                  setState(() => _isActive = val),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),

              // ---- Footer tombol (selalu terlihat) ----
              const Divider(height: 1),
              Padding(
                padding: const EdgeInsets.fromLTRB(28, 16, 28, 20),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    OutlinedButton(
                      onPressed:
                          _isSaving ? null : () => Navigator.of(context).pop(),
                      style: OutlinedButton.styleFrom(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 22,
                          vertical: 14,
                        ),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10),
                        ),
                      ),
                      child: Text(
                        'Batal',
                        style: GoogleFonts.plusJakartaSans(fontSize: 13),
                      ),
                    ),
                    const SizedBox(width: 12),
                    ElevatedButton(
                      onPressed: _isSaving ? null : _saveAnnouncement,
                      style: ElevatedButton.styleFrom(
                        elevation: 0,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 22,
                          vertical: 14,
                        ),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10),
                        ),
                        backgroundColor: Colors.blue,
                        foregroundColor: Colors.white,
                      ),
                      child: _isSaving
                          ? const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(
                                color: Colors.white,
                                strokeWidth: 2,
                              ),
                            )
                          : Text(
                              isEdit
                                  ? 'Perbarui Pengumuman'
                                  : 'Simpan Pengumuman',
                              style: GoogleFonts.plusJakartaSans(fontSize: 13),
                            ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
