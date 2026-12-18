import 'dart:async';

import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:share_plus/share_plus.dart';

import '../../core/models/audiobook.dart';
import '../../features/group_listen/group_listen_controller.dart';
import '../../features/group_listen/sync_protocol.dart';
import '../../state/vellum_providers.dart';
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

class _GroupListenSheet extends ConsumerStatefulWidget {
  const _GroupListenSheet({this.initialInvite});

  final String? initialInvite;

  @override
  ConsumerState<_GroupListenSheet> createState() => _GroupListenSheetState();
}

class _GroupListenSheetState extends ConsumerState<_GroupListenSheet> {
  late final TextEditingController _relayController;
  late final TextEditingController _joinController;
  bool _busy = false;
  bool _copiedFeedback = false;

  @override
  void initState() {
    super.initState();
    final savedRelay = ref.read(settingsProvider).value?.groupRelayUrl ?? '';
    final parsedInvite = widget.initialInvite == null
        ? null
        : parseRoomInvite(widget.initialInvite!);
    final initialRelay = savedRelay.trim().isNotEmpty
        ? savedRelay.trim()
        : (parsedInvite?.relayUrl ?? '');
    _relayController = TextEditingController(text: initialRelay);
    _joinController = TextEditingController(
      text: widget.initialInvite?.trim() ?? '',
    );
  }

  @override
  void dispose() {
    _relayController.dispose();
    _joinController.dispose();
    super.dispose();
  }

  Future<void> _persistRelayIfChanged(String raw) async {
    final trimmed = raw.trim();
    final current = ref.read(settingsProvider).value?.groupRelayUrl ?? '';
    if (trimmed == current) return;
    await ref.read(settingsProvider.notifier).patch(
          (s) => s.copyWith(
            groupRelayUrl: trimmed,
            clearGroupRelayUrl: trimmed.isEmpty,
          ),
        );
  }

  Future<void> _startRoom() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final relayUrl = _relayController.text.trim();
      await _persistRelayIfChanged(relayUrl);
      await ref
          .read(groupListenControllerProvider)
          .startRoom(relayUrl: relayUrl);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _joinRoom() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final invite = _joinController.text.trim();
      final fallbackRelay = _relayController.text.trim();
      await _persistRelayIfChanged(fallbackRelay);
      await ref.read(groupListenControllerProvider).joinRoom(
            inviteInput: invite,
            fallbackRelayUrl: fallbackRelay.isEmpty ? null : fallbackRelay,
          );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _copyLink(String link) async {
    await Clipboard.setData(ClipboardData(text: link));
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
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: VellumPalette.surfaceElevated,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: VellumPalette.hairline),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text(
                'Sync Relay URL',
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: VellumPalette.textPrimary,
                ),
              ),
              const SizedBox(height: 4),
              const Text(
                'Your Cloudflare Worker address (leave blank if joining by full invite link).',
                style: TextStyle(
                  fontSize: 12,
                  color: VellumPalette.textSecondary,
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _relayController,
                keyboardType: TextInputType.url,
                autocorrect: false,
                onSubmitted: _persistRelayIfChanged,
                decoration: InputDecoration(
                  hintText: 'https://vellum-sync-relay.<you>.workers.dev',
                  isDense: true,
                  filled: true,
                  fillColor: VellumPalette.bg,
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(10),
                    borderSide: const BorderSide(color: VellumPalette.hairline),
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: VellumPalette.surfaceElevated,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: VellumPalette.hairline),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                playbackBook == null
                    ? 'Open an audiobook to start a room'
                    : 'Host "${playbackBook.book.displayTitle}"',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                  color: VellumPalette.textPrimary,
                ),
              ),
              const SizedBox(height: 4),
              const Text(
                'Create a room link so friends with the same book stay synced.',
                style: TextStyle(
                  fontSize: 12,
                  color: VellumPalette.textSecondary,
                ),
              ),
              const SizedBox(height: 12),
              FilledButton.icon(
                onPressed: (_busy || playbackBook == null) ? null : _startRoom,
                icon: const Icon(Icons.podcasts_rounded, size: 18),
                label: const Text('Start Room'),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: VellumPalette.surfaceElevated,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: VellumPalette.hairline),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text(
                'Join a Room',
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                  color: VellumPalette.textPrimary,
                ),
              ),
              const SizedBox(height: 4),
              const Text(
                'Paste an invite link or enter a 6-character room code.',
                style: TextStyle(
                  fontSize: 12,
                  color: VellumPalette.textSecondary,
                ),
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _joinController,
                      autocorrect: false,
                      onSubmitted: (_) => _joinRoom(),
                      decoration: InputDecoration(
                        hintText: 'Code or https://.../r/XXXXXX',
                        isDense: true,
                        filled: true,
                        fillColor: VellumPalette.bg,
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(10),
                          borderSide:
                              const BorderSide(color: VellumPalette.hairline),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  FilledButton(
                    onPressed: _busy ? null : _joinRoom,
                    style: FilledButton.styleFrom(
                      backgroundColor: accent.withValues(alpha: 0.18),
                      foregroundColor: accent,
                    ),
                    child: const Text('Join'),
                  ),
                ],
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
  }) {
    final shareLink = groupState.shareLink;
    final roomState = groupState.roomState;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: accent.withValues(alpha: 0.10),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: accent.withValues(alpha: 0.35)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'ROOM CODE',
                          style: TextStyle(
                            fontSize: 10.5,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 1.1,
                            color: VellumPalette.textSecondary,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          groupState.roomCode ?? '',
                          style: vellumDisplayStyle.copyWith(
                            fontSize: 24,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 3,
                            color: accent,
                          ),
                        ),
                      ],
                    ),
                  ),
                  Text(
                    '${groupState.memberCount} ${groupState.memberCount == 1 ? 'listener' : 'listeners'}',
                    style: const TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      color: VellumPalette.textSecondary,
                    ),
                  ),
                ],
              ),
              if (groupState.activityMessage != null) ...[
                const SizedBox(height: 8),
                Text(
                  groupState.activityMessage!,
                  style: const TextStyle(
                    fontSize: 12.5,
                    color: VellumPalette.textPrimary,
                  ),
                ),
              ],
              const SizedBox(height: 12),
              Row(
                children: [
                  if (shareLink != null) ...[
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: () => _copyLink(shareLink),
                        style: OutlinedButton.styleFrom(
                          padding: const EdgeInsets.symmetric(horizontal: 10),
                        ),
                        icon: Icon(
                          _copiedFeedback
                              ? Icons.check_rounded
                              : Icons.copy_rounded,
                          size: 16,
                        ),
                        label: Text(
                          _copiedFeedback ? 'Copied' : 'Copy',
                          maxLines: 1,
                          softWrap: false,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: FilledButton.icon(
                        onPressed: () =>
                            _shareLink(shareLink, roomState?.bookTitle),
                        style: FilledButton.styleFrom(
                          padding: const EdgeInsets.symmetric(horizontal: 10),
                        ),
                        icon: const Icon(Icons.share_rounded, size: 16),
                        label: const Text(
                          'Share',
                          maxLines: 1,
                          softWrap: false,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                  ],
                  OutlinedButton(
                    onPressed: () =>
                        ref.read(groupListenControllerProvider).leaveRoom(),
                    style: OutlinedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      foregroundColor: Theme.of(context).colorScheme.error,
                    ),
                    child: const Text(
                      'Leave',
                      maxLines: 1,
                      softWrap: false,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: VellumPalette.surfaceElevated,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: VellumPalette.hairline),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'YOUR LOCAL COPY',
                          style: TextStyle(
                            fontSize: 10.5,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 1.0,
                            color: VellumPalette.textSecondary,
                          ),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          matchedBook?.book.displayTitle ??
                              'No book matched yet',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w700,
                            color: matchedBook != null
                                ? VellumPalette.textPrimary
                                : Theme.of(context).colorScheme.error,
                          ),
                        ),
                        if (roomState != null &&
                            roomState.bookTitle.isNotEmpty) ...[
                          const SizedBox(height: 2),
                          Text(
                            'Room: ${roomState.bookTitle}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 12,
                              color: VellumPalette.textSecondary,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  OutlinedButton(
                    onPressed: () => _pickMatchedBook(
                      roomState,
                      groupState.matchedBookId,
                    ),
                    child: const Text('Pick Book'),
                  ),
                ],
              ),
            ],
          ),
        ),
        if (groupState.members.isNotEmpty) ...[
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final member in groupState.members)
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 6,
                  ),
                  decoration: BoxDecoration(
                    color: VellumPalette.surfaceElevated,
                    borderRadius: BorderRadius.circular(999),
                    border: Border.all(color: VellumPalette.hairline),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        member.online
                            ? Icons.headphones_rounded
                            : Icons.wifi_off_rounded,
                        size: 13,
                        color: member.clientId == groupState.clientId
                            ? accent
                            : VellumPalette.textSecondary,
                      ),
                      const SizedBox(width: 6),
                      Text(
                        member.clientId == groupState.clientId
                            ? '${member.name} (You)'
                            : member.online
                                ? member.name
                                : '${member.name} · reconnecting…',
                        style: TextStyle(
                          fontSize: 12,
                          color: member.online
                              ? VellumPalette.textPrimary
                              : VellumPalette.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ],
      ],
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
        borderRadius: BorderRadius.circular(999),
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
        borderRadius: BorderRadius.circular(12),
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
                      borderRadius: BorderRadius.circular(12),
                      child: Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: selected
                              ? accent.withValues(alpha: 0.14)
                              : VellumPalette.surfaceElevated,
                          borderRadius: BorderRadius.circular(12),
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
