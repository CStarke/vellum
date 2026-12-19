import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:share_plus/share_plus.dart';

import '../../core/models/audiobook.dart';
import '../../core/utils/debug_log.dart';
import '../../features/group_listen/group_listen_controller.dart';
import '../../features/group_listen/sync_protocol.dart';
import '../../state/vellum_providers.dart';
import '../theme/rustic.dart';
import '../theme/vellum_theme.dart';

Future<void> showGroupListenSheet(
  BuildContext context, {
  String? initialInvite,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    builder: (_) => _GroupListenSheet(initialInvite: initialInvite),
  );
}

const String _defaultName = 'Listener';

class _GroupListenSheet extends ConsumerStatefulWidget {
  const _GroupListenSheet({this.initialInvite});

  final String? initialInvite;

  @override
  ConsumerState<_GroupListenSheet> createState() => _GroupListenSheetState();
}

class _GroupListenSheetState extends ConsumerState<_GroupListenSheet> {
  late final SettingsNotifier _settings;
  late final TextEditingController _joinController;
  final _nameController = TextEditingController();
  final _nameFocus = FocusNode();

  /// The saved name, or null until settings have loaded.
  String? _savedName;
  String? _inviteCode;
  bool _busy = false;
  bool _copiedFeedback = false;

  @override
  void initState() {
    super.initState();
    _settings = ref.read(settingsProvider.notifier);
    final invite = widget.initialInvite;
    _inviteCode = invite == null ? null : parseRoomInvite(invite)?.roomCode;
    _joinController = TextEditingController(text: _inviteCode ?? '');
    _nameFocus.addListener(() {
      if (!_nameFocus.hasFocus) unawaited(_commitName());
    });
    ref.listenManual(
      settingsProvider.select((s) => s.value?.listenerName),
      (_, name) {
        if (name == null) return;
        final firstLoad = _savedName == null;
        _savedName = name;
        if (firstLoad || !_nameFocus.hasFocus) {
          // The default name shows as the hint, inviting people to set one.
          _nameController.text = name == _defaultName ? '' : name;
        }
      },
      fireImmediately: true,
    );
  }

  @override
  void dispose() {
    // Covers swiping the sheet away mid-edit. Providers can't change while the
    // widget tree is being torn down, so save just after.
    final commit = _commitName;
    final name = _nameController.text;
    Future.microtask(() => commit(name));
    _nameFocus.dispose();
    _nameController.dispose();
    _joinController.dispose();
    super.dispose();
  }

  Future<void> _commitName([String? text]) async {
    final saved = _savedName;
    if (saved == null) return;
    final trimmed = (text ?? _nameController.text).trim();
    final name = trimmed.isEmpty ? _defaultName : trimmed;
    if (name == saved) return;
    _savedName = name;
    try {
      await _settings.patch((s) => s.copyWith(listenerName: name));
    } catch (e) {
      vlog('party', 'Saving the display name failed', e);
    }
  }

  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await _commitName();
      await action();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _startRoom() =>
      _run(() => ref.read(groupListenControllerProvider).startRoom());

  Future<void> _joinRoom() => _run(() {
        final code = _joinController.text.trim();
        // A tapped link also says which relay its room is on, so use all of it
        // unless a different code was typed over it.
        final invite =
            code == _inviteCode ? widget.initialInvite! : code;
        return ref
            .read(groupListenControllerProvider)
            .joinRoom(inviteInput: invite);
      });

  Future<void> _copyCode(String code) async {
    await Clipboard.setData(ClipboardData(text: code));
    if (!mounted) return;
    setState(() => _copiedFeedback = true);
    Future<void>.delayed(const Duration(seconds: 2), () {
      if (mounted) setState(() => _copiedFeedback = false);
    });
  }

  Future<void> _shareLink(String link, String? bookTitle) async {
    final label = (bookTitle != null && bookTitle.isNotEmpty)
        ? 'Join my Listening Party for "$bookTitle" on Vellum:\n$link'
        : 'Join my Listening Party on Vellum:\n$link';
    await SharePlus.instance.share(ShareParams(text: label));
  }

  Future<void> _pickMatchedBook(
    RoomPlaybackState? roomState,
    String? currentMatchedId,
  ) async {
    final books = ref.read(booksProvider).value ?? const <BookWithDetails>[];
    if (books.isEmpty) return;
    final candidates = matchLocalBooks(
      books,
      remoteTitle: roomState?.bookTitle ?? '',
      remoteDurationMs: roomState?.totalDurationMs ?? 0,
    );
    if (!mounted) return;

    final chosen = await showModalBottomSheet<BookWithDetails>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => _BookMatchPickerSheet(
        candidates: candidates,
        selectedBookId: currentMatchedId,
      ),
    );
    if (chosen != null) {
      await ref
          .read(groupListenControllerProvider)
          .selectMatchedBook(chosen, syncToRoom: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final groupState =
        ref.watch(groupListenStateProvider).value ?? const GroupListenState();
    final playbackBook = ref.watch(
      playbackSnapshotProvider.select((s) => s.value?.book),
    );
    final books = ref.watch(booksProvider).value ?? const <BookWithDetails>[];
    final accent = Theme.of(context).colorScheme.primary;
    final bottomInset = MediaQuery.viewInsetsOf(context).bottom;

    BookWithDetails? matchedBook;
    if (groupState.matchedBookId != null) {
      for (final b in books) {
        if (b.book.id == groupState.matchedBookId) {
          matchedBook = b;
          break;
        }
      }
    }

    return SafeArea(
      top: false,
      child: Padding(
        padding: EdgeInsets.fromLTRB(20, 10, 20, 24 + bottomInset),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Center(child: VellumSheetHandle()),
              const SizedBox(height: 14),
              Row(
                children: [
                  Icon(Icons.group_rounded, color: accent, size: 22),
                  const SizedBox(width: 8),
                  Text(
                    'Listening Party',
                    style: vellumDisplayStyle.copyWith(
                      fontSize: 20,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const Spacer(),
                  if (groupState.isInRoom)
                    _StatusBadge(status: groupState.status, accent: accent),
                ],
              ),
              if (groupState.errorMessage != null) ...[
                const SizedBox(height: 12),
                _BannerBox(
                  icon: Icons.error_outline_rounded,
                  color: Theme.of(context).colorScheme.error,
                  text: groupState.errorMessage!,
                ),
              ],
              const SizedBox(height: 14),
              if (!groupState.isInRoom)
                _buildJoinOrStartView(
                  context: context,
                  accent: accent,
                  playbackBook: playbackBook,
                )
              else
                _buildInRoomView(
                  context: context,
                  accent: accent,
                  groupState: groupState,
                  matchedBook: matchedBook,
                  books: books,
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildJoinOrStartView({
    required BuildContext context,
    required Color accent,
    required BookWithDetails? playbackBook,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextField(
          controller: _nameController,
          focusNode: _nameFocus,
          textCapitalization: TextCapitalization.words,
          textInputAction: TextInputAction.done,
          inputFormatters: [LengthLimitingTextInputFormatter(40)],
          decoration: const InputDecoration(
            labelText: 'Your name',
            hintText: _defaultName,
            floatingLabelBehavior: FloatingLabelBehavior.always,
          ),
        ),
        const SizedBox(height: 14),
        IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Without a book (opened from an invite link) joining is all you
              // can do.
              if (playbackBook != null) ...[
                Expanded(
                  // Level with the code box's fill, inside its faint border.
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 1),
                    child: FilledButton(
                      onPressed: _busy ? null : _startRoom,
                      style: FilledButton.styleFrom(
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                      child: const FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text('Start a party', maxLines: 1),
                      ),
                    ),
                  ),
                ),
                const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 10),
                  child: Center(
                    child: Text(
                      'or',
                      style: TextStyle(
                        fontSize: 12.5,
                        color: VellumPalette.textSecondary,
                      ),
                    ),
                  ),
                ),
              ],
              Expanded(
                child: TextField(
                  controller: _joinController,
                  autocorrect: false,
                  enableSuggestions: false,
                  textCapitalization: TextCapitalization.characters,
                  textInputAction: TextInputAction.go,
                  inputFormatters: [_RoomCodeFormatter()],
                  onSubmitted: (_) => _joinRoom(),
                  decoration: InputDecoration(
                    hintText: 'Room code',
                    suffixIconConstraints: const BoxConstraints.tightFor(
                      width: 44,
                      height: 36,
                    ),
                    suffixIcon: IconButton(
                      tooltip: 'Join',
                      padding: EdgeInsets.zero,
                      onPressed: _busy ? null : _joinRoom,
                      color: accent,
                      icon: const Icon(Icons.arrow_forward_rounded, size: 20),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildInRoomView({
    required BuildContext context,
    required Color accent,
    required GroupListenState groupState,
    required BookWithDetails? matchedBook,
    required List<BookWithDetails> books,
  }) {
    final code = groupState.roomCode ?? '';
    final shareLink = groupState.shareLink;
    final roomState = groupState.roomState;
    final errorColor = Theme.of(context).colorScheme.error;
    final showBook = roomState != null &&
        !isClearBookMatch(books, matchedBook?.book.id, roomState);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: _StampedCode(code: code, ink: accent),
              ),
            ),
            IconButton(
              tooltip: _copiedFeedback ? 'Copied' : 'Copy code',
              onPressed: () => _copyCode(code),
              icon: Icon(
                _copiedFeedback ? Icons.check_rounded : Icons.copy_rounded,
                size: 20,
              ),
            ),
            if (shareLink != null)
              IconButton(
                tooltip: 'Share invite link',
                onPressed: () => _shareLink(shareLink, roomState?.bookTitle),
                icon: const Icon(Icons.share_rounded, size: 20),
              ),
          ],
        ),
        if (groupState.members.isNotEmpty) ...[
          const SizedBox(height: 4),
          Text.rich(
            TextSpan(
              children: [
                for (final (i, member) in groupState.members.indexed) ...[
                  if (i > 0)
                    const TextSpan(
                      text: '  ·  ',
                      style: TextStyle(color: VellumPalette.textMuted),
                    ),
                  if (member.clientId == groupState.clientId)
                    TextSpan(
                      text: '${member.name} (You)',
                      style: TextStyle(color: accent),
                    )
                  else if (member.online)
                    TextSpan(text: member.name)
                  else
                    TextSpan(
                      text: '${member.name} (reconnecting…)',
                      style: const TextStyle(color: VellumPalette.textMuted),
                    ),
                ],
              ],
            ),
            style: const TextStyle(
              fontSize: 14,
              height: 1.4,
              fontWeight: FontWeight.w600,
              color: VellumPalette.textPrimary,
            ),
          ),
        ],
        if (groupState.activityMessage != null) ...[
          const SizedBox(height: 6),
          Text(
            groupState.activityMessage!,
            style: const TextStyle(
              fontSize: 12.5,
              color: VellumPalette.textSecondary,
            ),
          ),
        ],
        if (showBook) ...[
          const SizedBox(height: 6),
          Row(
            children: [
              Expanded(
                child: Text(
                  matchedBook != null
                      ? 'Playing: ${matchedBook.book.displayTitle}'
                      : roomState.bookTitle.isEmpty
                          ? 'No matching book'
                          : 'No match for "${roomState.bookTitle}"',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13,
                    color: matchedBook != null
                        ? VellumPalette.textPrimary
                        : errorColor,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              TextButton(
                onPressed: () =>
                    _pickMatchedBook(roomState, groupState.matchedBookId),
                child: Text(matchedBook != null ? 'Change' : 'Pick book'),
              ),
            ],
          ),
        ],
        const SizedBox(height: 14),
        OutlinedButton(
          onPressed: () => ref.read(groupListenControllerProvider).leaveRoom(),
          style: OutlinedButton.styleFrom(foregroundColor: errorColor),
          child: const Text('Leave'),
        ),
      ],
    );
  }
}

/// Uppercases and keeps only what a room code can contain.
class _RoomCodeFormatter extends TextInputFormatter {
  static const _length = 6;

  static String _clean(String raw) =>
      raw.toUpperCase().replaceAll(RegExp('[^A-Z0-9]'), '');

  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    final cleaned = _clean(newValue.text);
    final text =
        cleaned.length > _length ? cleaned.substring(0, _length) : cleaned;
    final cursor = newValue.selection.end;
    final offset = cursor < 0
        ? text.length
        : _clean(newValue.text.substring(0, cursor)).length;
    return TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(
        offset: offset > text.length ? text.length : offset,
      ),
    );
  }
}

/// The room code, as if rubber-stamped a little crooked.
class _StampedCode extends StatelessWidget {
  const _StampedCode({required this.code, required this.ink});

  final String code;
  final Color ink;

  @override
  Widget build(BuildContext context) {
    final line = ink.withValues(alpha: 0.8);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
      child: Transform.rotate(
        angle: -0.025,
        // Ink that didn't take evenly.
        child: ShaderMask(
          blendMode: BlendMode.modulate,
          shaderCallback: (bounds) => const LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              Color(0xFFFFFFFF),
              Color(0xB8FFFFFF),
              Color(0xFFFFFFFF),
              Color(0xA6FFFFFF),
            ],
            stops: [0, 0.35, 0.6, 1],
          ).createShader(bounds),
          child: Container(
            padding: const EdgeInsets.all(2.5),
            decoration: BoxDecoration(
              border: Border.all(color: line, width: 2),
              borderRadius: BorderRadius.circular(vellumCornerRadius),
            ),
            child: Container(
              padding: const EdgeInsets.fromLTRB(12, 5, 9, 3),
              decoration: BoxDecoration(
                border: Border.all(color: line, width: 0.8),
                borderRadius: BorderRadius.circular(2),
              ),
              child: Text(
                code,
                style: vellumDisplayStyle.copyWith(
                  fontSize: 26,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 3,
                  color: ink,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _StatusBadge extends StatelessWidget {
  const _StatusBadge({required this.status, required this.accent});

  final GroupListenStatus status;
  final Color accent;

  @override
  Widget build(BuildContext context) {
    final (label, color) = switch (status) {
      GroupListenStatus.connected => ('Live', accent),
      GroupListenStatus.connecting => ('Connecting', VellumPalette.textSecondary),
      GroupListenStatus.reconnecting =>
        ('Reconnecting', VellumPalette.textSecondary),
      GroupListenStatus.idle => ('Offline', VellumPalette.textMuted),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(vellumCornerRadius),
        border: Border.all(color: color.withValues(alpha: 0.45)),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 11.5,
          fontWeight: FontWeight.w700,
          color: color,
        ),
      ),
    );
  }
}

class _BannerBox extends StatelessWidget {
  const _BannerBox({
    required this.icon,
    required this.color,
    required this.text,
  });

  final IconData icon;
  final Color color;
  final String text;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(vellumCornerRadius),
        border: Border.all(color: color.withValues(alpha: 0.45)),
      ),
      child: Row(
        children: [
          Icon(icon, size: 17, color: color),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              text,
              style: const TextStyle(
                fontSize: 12.5,
                color: VellumPalette.textPrimary,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _BookMatchPickerSheet extends StatelessWidget {
  const _BookMatchPickerSheet({
    required this.candidates,
    required this.selectedBookId,
  });

  final List<BookMatchCandidate> candidates;
  final String? selectedBookId;

  @override
  Widget build(BuildContext context) {
    final accent = Theme.of(context).colorScheme.primary;
    return SafeArea(
      top: false,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.65,
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 10, 20, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Center(child: VellumSheetHandle()),
              const SizedBox(height: 14),
              Text(
                'Pick Your Local Copy',
                style: vellumDisplayStyle.copyWith(
                  fontSize: 18,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 10),
              Flexible(
                child: ListView.separated(
                  shrinkWrap: true,
                  itemCount: candidates.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 8),
                  itemBuilder: (ctx, i) {
                    final item = candidates[i];
                    final book = item.book.book;
                    final selected = book.id == selectedBookId;
                    return InkWell(
                      onTap: () => Navigator.of(ctx).pop(item.book),
                      borderRadius: BorderRadius.circular(vellumCornerRadius),
                      child: Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: selected
                              ? accent.withValues(alpha: 0.14)
                              : VellumPalette.surfaceElevated,
                          borderRadius: BorderRadius.circular(vellumCornerRadius),
                          border: Border.all(
                            color: selected ? accent : VellumPalette.hairline,
                          ),
                        ),
                        child: Row(
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    book.displayTitle,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontSize: 14,
                                      fontWeight: FontWeight.w700,
                                      color: VellumPalette.textPrimary,
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    '${book.creditLine} · ${item.editionDifferenceLabel}',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontSize: 12,
                                      color: VellumPalette.textSecondary,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            if (selected)
                              Icon(Icons.check_circle_rounded, color: accent),
                          ],
                        ),
                      ),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
