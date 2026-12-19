import { DurableObject } from 'cloudflare:workers';

interface Env {
  ROOMS: DurableObjectNamespace<ListenRoom>;
  /** Connection attempts per network address. Limit lives in wrangler.toml. */
  CONNECT_LIMITER?: RateLimit;
}

interface RoomState {
  seq: number;
  bookTitle: string;
  totalDurationMs: number;
  playing: boolean;
  globalPositionMs: number;
  speed: number;
  chapterIndex?: number | null;
  chapterTitle?: string | null;
  positionInChapterMs?: number | null;
  /** Chapters in the sender's edition (absent from older clients). */
  chapterCount?: number | null;
  updatedById?: string;
  updatedByName?: string;
  actionLabel?: string;
  serverTimeMs: number;
}

interface ClientMeta {
  clientId: string;
  name: string;
  joinedAt: number;
  /** Last time any message arrived on this socket (liveness). */
  lastSeenMs?: number;
  /** Socket is closing because the member left or timed out. */
  left?: boolean;
  /** Socket was superseded by a newer connection with the same clientId. */
  replaced?: boolean;
  online?: boolean;
  /** Messages this socket may still send right now; refills over time. */
  tokens?: number;
  /** Socket is being closed for flooding; ignore anything else it sends. */
  limited?: boolean;
}

type PendingOfflineMap = Record<string, { name: string; joinedAt: number; deadlineMs: number }>;

/** How long an abruptly closed member stays listed (as reconnecting). */
const RECONNECT_GRACE_MS = 20_000;
/** A socket that sends nothing for this long is treated as dead. Clients ping every 10s. */
const LIVENESS_TIMEOUT_MS = 30_000;
/** How often the liveness sweep runs while any socket is connected. */
const SWEEP_INTERVAL_MS = 10_000;

// Abuse limits. A listener sends ~12 messages a minute plus one per tap, so
// these sit far above real use. If one is ever hit by accident, the app
// reconnects by itself within seconds and resyncs to the room.
/** Messages a socket can send at once before the refill rate matters. */
const MESSAGE_BURST = 300;
/** Sustained messages per second: ~10x a normal listener. */
const MESSAGE_REFILL_PER_SEC = 2;
/** Real messages are under 2 KB. */
const MAX_MESSAGE_CHARS = 16_384;
const MAX_ROOM_SOCKETS = 100;
const MAX_NAME_CHARS = 100;
const MAX_CLIENT_ID_CHARS = 100;

function normalizeRoomCode(raw: string | null | undefined): string | null {
  if (!raw) return null;
  const cleaned = raw.trim().toUpperCase().replace(/[^A-Z0-9-]/g, '');
  if (cleaned.length < 4 || cleaned.length > 24) return null;
  return cleaned;
}

/**
 * Whether this address may open another connection. Many people can share one
 * address (households, mobile carriers), so the limit is deliberately high, and
 * any doubt (no address, limiter unavailable) lets the connection through.
 */
async function mayConnect(request: Request, env: Env): Promise<boolean> {
  const ip = request.headers.get('cf-connecting-ip');
  if (!ip || !env.CONNECT_LIMITER) return true;
  try {
    return (await env.CONNECT_LIMITER.limit({ key: addressKey(ip) })).success;
  } catch (e) {
    console.warn('Connect limiter unavailable', e);
    return true;
  }
}

/** One IPv6 customer controls a whole /64, so count that rather than each address. */
function addressKey(ip: string): string {
  if (!ip.includes(':')) return ip;
  const [head, tail] = ip.split('::');
  const groups = head ? head.split(':') : [];
  if (tail !== undefined) {
    const tailGroups = tail ? tail.split(':') : [];
    while (groups.length + tailGroups.length < 8) groups.push('0');
    groups.push(...tailGroups);
  }
  return groups.slice(0, 4).map((g) => g.replace(/^0+(?=.)/, '')).join(':');
}

function escapeHtml(input: string): string {
  return input
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;')
    .replaceAll('"', '&quot;')
    .replaceAll("'", '&#39;');
}

function landingHtml(roomCode: string, origin: string): string {
  const safeCode = escapeHtml(roomCode);
  const wsRelay = origin.replace(/^http/, 'ws');
  const deepLink = `vellum://listen?room=${encodeURIComponent(roomCode)}&relay=${encodeURIComponent(wsRelay)}`;
  const safeDeepLink = escapeHtml(deepLink);
  return `<!doctype html>
<html lang="en">
<head>
  <meta charset="utf-8" />
  <meta name="viewport" content="width=device-width,initial-scale=1" />
  <title>Vellum • Listening Party</title>
  <style>
    body { margin:0; font-family: Georgia, serif; background:#14110F; color:#EFE8DC; display:grid; place-items:center; min-height:100vh; padding:24px; }
    .card { max-width:400px; width:100%; background:#1E1916; border:1px solid #362D27; border-radius:18px; padding:28px; text-align:center; }
    h1 { font-size:22px; margin:0 0 8px; }
    p { color:#A89C8E; font-size:14px; line-height:1.5; margin:0 0 20px; }
    .code { font-family: monospace; font-size:24px; letter-spacing:3px; color:#D49B54; background:#28211C; border:1px solid #362D27; border-radius:12px; padding:12px; margin-bottom:20px; }
    a.btn { display:block; background:#D49B54; color:#14110F; font-weight:700; text-decoration:none; padding:14px 18px; border-radius:12px; }
  </style>
</head>
<body>
  <div class="card">
    <h1>Vellum Listening Party</h1>
    <p>Tap below to join the listening party in Vellum, or enter this room code inside the app:</p>
    <div class="code">${safeCode}</div>
    <a class="btn" href="${safeDeepLink}">Open in Vellum</a>
  </div>
  <script>window.location.href = ${JSON.stringify(deepLink)};</script>
</body>
</html>`;
}

export default {
  async fetch(request: Request, env: Env): Promise<Response> {
    const url = new URL(request.url);

    if (url.pathname === '/health') {
      return Response.json({ ok: true, service: 'vellum-sync-relay' });
    }

    if (url.pathname.startsWith('/r/')) {
      const code = normalizeRoomCode(url.pathname.slice(3));
      if (!code) {
        return new Response('Invalid room code', { status: 400 });
      }
      return new Response(landingHtml(code, url.origin), {
        headers: { 'content-type': 'text/html; charset=utf-8' },
      });
    }

    if (url.pathname === '/ws') {
      const code = normalizeRoomCode(url.searchParams.get('room'));
      if (!code) {
        return new Response('Missing or invalid room code', { status: 400 });
      }
      if (request.headers.get('Upgrade')?.toLowerCase() !== 'websocket') {
        return new Response('Expected WebSocket upgrade', { status: 426 });
      }
      if (!(await mayConnect(request, env))) {
        return new Response('Too many connections, try again shortly', {
          status: 429,
          headers: { 'retry-after': '60' },
        });
      }
      const id = env.ROOMS.idFromName(code);
      const stub = env.ROOMS.get(id);
      return stub.fetch(request);
    }

    return new Response('Vellum Sync Relay', { status: 200 });
  },
};

export class ListenRoom extends DurableObject<Env> {
  async fetch(request: Request): Promise<Response> {
    if (this.ctx.getWebSockets().length >= MAX_ROOM_SOCKETS) {
      return new Response('Room is full', { status: 503 });
    }
    const pair = new WebSocketPair();
    const [client, server] = Object.values(pair);
    this.ctx.acceptWebSocket(server);
    const now = Date.now();
    server.serializeAttachment({
      clientId: '',
      name: '',
      joinedAt: now,
      lastSeenMs: now,
    } satisfies ClientMeta);
    await this.ensureSweepAlarm(now);
    return new Response(null, { status: 101, webSocket: client });
  }

  // ---------------------------------------------------------------------------
  // Helpers
  // ---------------------------------------------------------------------------

  private meta(ws: WebSocket): ClientMeta | null {
    return (ws.deserializeAttachment() as ClientMeta | null) ?? null;
  }

  private isLive(meta: ClientMeta | null): meta is ClientMeta {
    return Boolean(meta?.clientId) && !meta!.left && !meta!.replaced;
  }

  private getMembers(except?: WebSocket): ClientMeta[] {
    const seen = new Map<string, ClientMeta>();
    for (const ws of this.ctx.getWebSockets()) {
      if (ws === except) continue;
      const meta = this.meta(ws);
      if (this.isLive(meta)) {
        seen.set(meta.clientId, {
          clientId: meta.clientId,
          name: meta.name,
          joinedAt: meta.joinedAt,
          online: true,
        });
      }
    }
    return [...seen.values()].sort(
      (a, b) => a.joinedAt - b.joinedAt || a.clientId.localeCompare(b.clientId),
    );
  }

  private getRosterWithPending(
    pending: PendingOfflineMap,
    except?: WebSocket,
  ): ClientMeta[] {
    const seen = new Map<string, ClientMeta>();
    for (const member of this.getMembers(except)) {
      seen.set(member.clientId, member);
    }
    for (const [clientId, entry] of Object.entries(pending)) {
      if (!seen.has(clientId)) {
        seen.set(clientId, {
          clientId,
          name: entry.name,
          joinedAt: entry.joinedAt,
          online: false,
        });
      }
    }
    return [...seen.values()].sort(
      (a, b) => a.joinedAt - b.joinedAt || a.clientId.localeCompare(b.clientId),
    );
  }

  private broadcast(payload: unknown, except?: WebSocket): void {
    const encoded = JSON.stringify(payload);
    for (const ws of this.ctx.getWebSockets()) {
      if (ws === except) continue;
      if (!this.isLive(this.meta(ws))) continue;
      try {
        ws.send(encoded);
      } catch {
        // Closed socket cleanup occurs in webSocketClose/Error.
      }
    }
  }

  private send(ws: WebSocket, payload: unknown): void {
    try {
      ws.send(JSON.stringify(payload));
    } catch {
      // Socket already gone.
    }
  }

  private closeQuietly(ws: WebSocket, code: number, reason: string): void {
    try {
      ws.close(code, reason);
    } catch {
      // Already closed.
    }
  }

  private async getPending(): Promise<PendingOfflineMap> {
    return (await this.ctx.storage.get<PendingOfflineMap>('pendingOffline')) ?? {};
  }

  private async putPending(pending: PendingOfflineMap): Promise<void> {
    if (Object.keys(pending).length === 0) {
      await this.ctx.storage.delete('pendingOffline');
    } else {
      await this.ctx.storage.put('pendingOffline', pending);
    }
  }

  /** Deletes all room storage when nobody is connected or within grace. */
  private async cleanupIfEmpty(pending: PendingOfflineMap, except?: WebSocket): Promise<boolean> {
    if (this.getMembers(except).length === 0 && Object.keys(pending).length === 0) {
      await this.ctx.storage.deleteAll();
      return true;
    }
    return false;
  }

  /** Schedules the next alarm: liveness sweep while sockets exist, or the earliest grace deadline. */
  private async scheduleAlarm(now: number, pending: PendingOfflineMap): Promise<void> {
    const candidates: number[] = Object.values(pending).map((p) => p.deadlineMs);
    if (this.ctx.getWebSockets().length > 0) {
      candidates.push(now + SWEEP_INTERVAL_MS);
    }
    if (candidates.length === 0) {
      await this.ctx.storage.deleteAlarm();
      return;
    }
    await this.ctx.storage.setAlarm(Math.max(now + 1, Math.min(...candidates)));
  }

  private async ensureSweepAlarm(now: number): Promise<void> {
    const current = await this.ctx.storage.getAlarm();
    if (current == null || current > now + SWEEP_INTERVAL_MS) {
      await this.ctx.storage.setAlarm(now + SWEEP_INTERVAL_MS);
    }
  }

  // ---------------------------------------------------------------------------
  // Messages
  // ---------------------------------------------------------------------------

  private refilledTokens(meta: ClientMeta | null, now: number): number {
    const elapsedSec = Math.max(0, now - (meta?.lastSeenMs ?? now)) / 1000;
    return Math.min(
      MESSAGE_BURST,
      (meta?.tokens ?? MESSAGE_BURST) + elapsedSec * MESSAGE_REFILL_PER_SEC,
    );
  }

  async webSocketMessage(ws: WebSocket, rawMessage: string | ArrayBuffer): Promise<void> {
    const now = Date.now();
    const current = this.meta(ws);
    if (current?.limited) return;
    const tokens = this.refilledTokens(current, now);
    const size = typeof rawMessage === 'string' ? rawMessage.length : rawMessage.byteLength;
    if (tokens < 1 || size > MAX_MESSAGE_CHARS) {
      if (current) {
        ws.serializeAttachment({ ...current, limited: true } satisfies ClientMeta);
      }
      console.warn(tokens < 1 ? 'Closed flooding socket' : 'Closed socket: oversized message');
      this.closeQuietly(ws, 1008, 'Too many or too large messages');
      return;
    }

    // Every message proves the socket is alive, and spends one token.
    if (current && !current.left && !current.replaced) {
      ws.serializeAttachment({
        ...current,
        lastSeenMs: now,
        tokens: tokens - 1,
      } satisfies ClientMeta);
    }

    if (typeof rawMessage !== 'string') return;
    let msg: Record<string, unknown>;
    try {
      msg = JSON.parse(rawMessage) as Record<string, unknown>;
    } catch {
      return;
    }

    const type = msg.type;

    if (type === 'ping') {
      this.send(ws, {
        type: 'pong',
        clientTimeMs: msg.clientTimeMs ?? now,
        serverTimeMs: now,
      });
      // Catch-up: if this joined client has missed a state change, resend it.
      const lastSeq = typeof msg.lastSeq === 'number' ? msg.lastSeq : null;
      if (lastSeq != null && this.isLive(current)) {
        const state = (await this.ctx.storage.get<RoomState>('state')) ?? null;
        if (state && state.seq > lastSeq) {
          this.send(ws, {
            type: 'room_state',
            isHeartbeat: false,
            catchUp: true,
            state,
            serverTimeMs: now,
          });
        }
      }
      return;
    }

    if (type === 'join') {
      await this.handleJoin(ws, msg, now);
      return;
    }

    if (type === 'update_state' || type === 'heartbeat') {
      await this.handleStateUpdate(ws, msg, type === 'heartbeat', now);
      return;
    }

    if (type === 'leave') {
      await this.handleLeave(ws, now);
    }
  }

  private async handleJoin(ws: WebSocket, msg: Record<string, unknown>, now: number): Promise<void> {
    const clientId = String(msg.clientId ?? '');
    const name =
      String(msg.name ?? 'Listener').trim().slice(0, MAX_NAME_CHARS) || 'Listener';
    if (!clientId || clientId.length > MAX_CLIENT_ID_CHARS) return;

    let state = (await this.ctx.storage.get<RoomState>('state')) ?? null;
    const incoming = msg.state as Partial<RoomState> | undefined;
    const canCreate = incoming != null && typeof incoming.bookTitle === 'string';

    if (!state && !canCreate) {
      // Nobody has started this room (typo, or the party already ended).
      ws.serializeAttachment({ clientId, name, joinedAt: now, left: true } satisfies ClientMeta);
      this.send(ws, { type: 'room_not_found', serverTimeMs: now });
      this.closeQuietly(ws, 4004, 'Room not found');
      return;
    }

    const pending = await this.getPending();
    const graceEntry = pending[clientId];
    const wasGraceReconnect = Boolean(graceEntry);
    if (wasGraceReconnect) {
      delete pending[clientId];
      await this.putPending(pending);
    }

    // Evict older sockets for the same client (half-open connections after a
    // network switch) so they can never linger as ghost members.
    let previousJoinedAt: number | undefined;
    for (const other of this.ctx.getWebSockets()) {
      if (other === ws) continue;
      const meta = this.meta(other);
      if (meta?.clientId === clientId && !meta.left && !meta.replaced) {
        previousJoinedAt = Math.min(previousJoinedAt ?? meta.joinedAt, meta.joinedAt);
        other.serializeAttachment({ ...meta, replaced: true } satisfies ClientMeta);
        this.closeQuietly(other, 4001, 'Replaced by a newer connection');
      }
    }
    const wasAlreadyListed = previousJoinedAt != null;

    ws.serializeAttachment({
      clientId,
      name,
      joinedAt: graceEntry?.joinedAt ?? previousJoinedAt ?? now,
      lastSeenMs: now,
      // Re-joining must not refill the allowance.
      tokens: this.meta(ws)?.tokens,
    } satisfies ClientMeta);

    if (!state && canCreate) {
      state = {
        seq: 1,
        bookTitle: incoming!.bookTitle!,
        totalDurationMs: Number(incoming!.totalDurationMs ?? 0),
        playing: Boolean(incoming!.playing),
        globalPositionMs: Number(incoming!.globalPositionMs ?? 0),
        speed: Number(incoming!.speed ?? 1.0),
        chapterIndex:
          incoming!.chapterIndex == null ? null : Number(incoming!.chapterIndex),
        chapterTitle: incoming!.chapterTitle ?? null,
        positionInChapterMs:
          incoming!.positionInChapterMs == null
            ? null
            : Number(incoming!.positionInChapterMs),
        chapterCount:
          incoming!.chapterCount == null ? null : Number(incoming!.chapterCount),
        updatedById: clientId,
        updatedByName: name,
        actionLabel: `${name} started room`,
        serverTimeMs: now,
      };
      await this.ctx.storage.put('state', state);
    }

    const members = this.getRosterWithPending(pending);
    this.send(ws, {
      type: 'welcome',
      clientId,
      memberCount: members.length,
      members,
      state,
      serverTimeMs: now,
    });
    const rejoined = wasGraceReconnect || wasAlreadyListed;
    this.broadcast(
      {
        type: 'presence',
        memberCount: members.length,
        members,
        message: rejoined ? null : `${name} joined`,
        serverTimeMs: now,
      },
      ws,
    );
    await this.scheduleAlarm(now, pending);
  }

  private async handleStateUpdate(
    ws: WebSocket,
    msg: Record<string, unknown>,
    isHeartbeat: boolean,
    now: number,
  ): Promise<void> {
    const meta = this.meta(ws);
    if (!this.isLive(meta)) return;
    const incoming = msg.state as Partial<RoomState> | undefined;
    if (!incoming || typeof incoming.bookTitle !== 'string') return;

    const prev = (await this.ctx.storage.get<RoomState>('state')) ?? null;

    // Heartbeats are only sent while the leader is playing. If the room is
    // paused, a heartbeat raced a pause from someone else: never let it
    // un-pause the room.
    if (isHeartbeat && prev && !prev.playing) {
      this.send(ws, { type: 'ack', seq: prev.seq, serverTimeMs: now });
      return;
    }

    const nextState: RoomState = {
      seq: (prev?.seq ?? 0) + 1,
      bookTitle: incoming.bookTitle,
      totalDurationMs: Number(incoming.totalDurationMs ?? prev?.totalDurationMs ?? 0),
      playing: Boolean(incoming.playing),
      globalPositionMs: Number(incoming.globalPositionMs ?? 0),
      speed: Number(incoming.speed ?? 1.0),
      chapterIndex:
        incoming.chapterIndex == null
          ? (prev?.chapterIndex ?? null)
          : Number(incoming.chapterIndex),
      chapterTitle: incoming.chapterTitle ?? prev?.chapterTitle ?? null,
      positionInChapterMs:
        incoming.positionInChapterMs == null
          ? (prev?.positionInChapterMs ?? null)
          : Number(incoming.positionInChapterMs),
      // Not inherited from prev: a different member may have another edition.
      chapterCount:
        incoming.chapterCount == null ? null : Number(incoming.chapterCount),
      updatedById: meta.clientId,
      updatedByName: meta.name,
      actionLabel: isHeartbeat
        ? prev?.actionLabel
        : String(msg.actionLabel ?? `${meta.name} updated playback`),
      serverTimeMs: now,
    };
    await this.ctx.storage.put('state', nextState);

    this.broadcast(
      {
        type: 'room_state',
        isHeartbeat,
        state: nextState,
        serverTimeMs: now,
      },
      ws,
    );
    this.send(ws, { type: 'ack', seq: nextState.seq, serverTimeMs: now });
  }

  private async handleLeave(ws: WebSocket, now: number): Promise<void> {
    const meta = this.meta(ws);
    if (meta) {
      ws.serializeAttachment({ ...meta, left: true } satisfies ClientMeta);
    }
    this.closeQuietly(ws, 1000, 'Left room');
    const pending = await this.getPending();
    if (meta?.clientId && pending[meta.clientId]) {
      delete pending[meta.clientId];
      await this.putPending(pending);
    }
    if (await this.cleanupIfEmpty(pending, ws)) return;
    const members = this.getRosterWithPending(pending, ws);
    this.broadcast(
      {
        type: 'presence',
        memberCount: members.length,
        members,
        message: meta?.name ? `${meta.name} left` : 'Listener left',
        serverTimeMs: now,
      },
      ws,
    );
  }

  // ---------------------------------------------------------------------------
  // Disconnects, grace, and liveness
  // ---------------------------------------------------------------------------

  async webSocketClose(ws: WebSocket): Promise<void> {
    const meta = this.meta(ws);
    const now = Date.now();
    const pending = await this.getPending();

    // Left, timed out, replaced, or never joined: already handled elsewhere.
    if (!this.isLive(meta)) {
      if (!(await this.cleanupIfEmpty(pending, ws))) {
        await this.scheduleAlarm(now, pending);
      }
      return;
    }

    // Ignore old socket close when a newer socket with the same clientId is already open.
    const members = this.getMembers(ws);
    if (members.some((m) => m.clientId === meta.clientId)) {
      return;
    }

    // Abrupt close (app killed, network dropped): keep them listed as
    // reconnecting for a short grace window.
    pending[meta.clientId] = {
      name: meta.name,
      joinedAt: meta.joinedAt,
      deadlineMs: now + RECONNECT_GRACE_MS,
    };
    await this.putPending(pending);
    await this.scheduleAlarm(now, pending);
    if (members.length > 0) {
      const roster = this.getRosterWithPending(pending, ws);
      this.broadcast(
        {
          type: 'presence',
          memberCount: roster.length,
          members: roster,
          message: null,
          serverTimeMs: now,
        },
        ws,
      );
    }
  }

  async webSocketError(ws: WebSocket): Promise<void> {
    await this.webSocketClose(ws);
  }

  async alarm(): Promise<void> {
    const now = Date.now();
    const pending = await this.getPending();
    const departed: string[] = [];

    // 1. Liveness sweep: close sockets that have gone silent (half-open
    //    connections the platform never reported as closed).
    const timedOut: ClientMeta[] = [];
    for (const ws of this.ctx.getWebSockets()) {
      const meta = this.meta(ws);
      if (!meta || meta.left || meta.replaced) continue;
      const lastSeen = meta.lastSeenMs ?? meta.joinedAt;
      if (now - lastSeen > LIVENESS_TIMEOUT_MS) {
        ws.serializeAttachment({ ...meta, left: true } satisfies ClientMeta);
        this.closeQuietly(ws, 4008, 'Timed out');
        if (meta.clientId) timedOut.push(meta);
      }
    }
    const stillLive = new Set(this.getMembers().map((m) => m.clientId));
    for (const meta of timedOut) {
      // They already missed 3 pings; skip the grace window entirely.
      if (!stillLive.has(meta.clientId)) {
        delete pending[meta.clientId];
        departed.push(meta.name);
      }
    }

    // 2. Expire grace entries for members who never came back.
    for (const [id, entry] of Object.entries(pending)) {
      if (entry.deadlineMs <= now) {
        delete pending[id];
        if (!stillLive.has(id)) departed.push(entry.name);
      }
    }
    await this.putPending(pending);

    if (await this.cleanupIfEmpty(pending)) return;
    await this.scheduleAlarm(now, pending);

    if (departed.length > 0) {
      const roster = this.getRosterWithPending(pending);
      const message =
        departed.length === 1
          ? `${departed[0]} disconnected`
          : `${departed.join(', ')} disconnected`;
      this.broadcast({
        type: 'presence',
        memberCount: roster.length,
        members: roster,
        message,
        serverTimeMs: now,
      });
    }
  }
}
