import { DurableObject } from 'cloudflare:workers';

interface Env {
  ROOMS: DurableObjectNamespace<ListenRoom>;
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
  updatedById?: string;
  updatedByName?: string;
  actionLabel?: string;
  serverTimeMs: number;
}

interface ClientMeta {
  clientId: string;
  name: string;
  joinedAt: number;
  left?: boolean;
  online?: boolean;
}

type PendingOfflineMap = Record<string, { name: string; joinedAt: number; deadlineMs: number }>;
const RECONNECT_GRACE_MS = 120_000;

function normalizeRoomCode(raw: string | null | undefined): string | null {
  if (!raw) return null;
  const cleaned = raw.trim().toUpperCase().replace(/[^A-Z0-9-]/g, '');
  if (cleaned.length < 4 || cleaned.length > 24) return null;
  return cleaned;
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
      const id = env.ROOMS.idFromName(code);
      const stub = env.ROOMS.get(id);
      return stub.fetch(request);
    }

    return new Response('Vellum Sync Relay', { status: 200 });
  },
};

export class ListenRoom extends DurableObject<Env> {
  async fetch(request: Request): Promise<Response> {
    const pair = new WebSocketPair();
    const [client, server] = Object.values(pair);
    this.ctx.acceptWebSocket(server);
    return new Response(null, { status: 101, webSocket: client });
  }

  private getMembers(except?: WebSocket): ClientMeta[] {
    const seen = new Map<string, ClientMeta>();
    for (const ws of this.ctx.getWebSockets()) {
      if (ws === except) continue;
      const meta = ws.deserializeAttachment() as ClientMeta | null;
      if (meta?.clientId && !meta.left) {
        seen.set(meta.clientId, { ...meta, online: true });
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
      try {
        ws.send(encoded);
      } catch {
        // Closed socket cleanup occurs in webSocketClose/Error.
      }
    }
  }

  async webSocketMessage(ws: WebSocket, rawMessage: string | ArrayBuffer): Promise<void> {
    if (typeof rawMessage !== 'string') return;
    let msg: Record<string, unknown>;
    try {
      msg = JSON.parse(rawMessage) as Record<string, unknown>;
    } catch {
      return;
    }

    const now = Date.now();
    const type = msg.type;

    if (type === 'ping') {
      ws.send(
        JSON.stringify({
          type: 'pong',
          clientTimeMs: msg.clientTimeMs ?? now,
          serverTimeMs: now,
        }),
      );
      return;
    }

    if (type === 'join') {
      const clientId = String(msg.clientId ?? '');
      const name = String(msg.name ?? 'Listener').trim() || 'Listener';
      if (!clientId) return;

      const pending =
        (await this.ctx.storage.get<PendingOfflineMap>('pendingOffline')) ?? {};
      const graceEntry = pending[clientId];
      const wasGraceReconnect = Boolean(graceEntry);
      if (wasGraceReconnect) {
        delete pending[clientId];
        if (Object.keys(pending).length === 0) {
          await this.ctx.storage.delete('pendingOffline');
        } else {
          await this.ctx.storage.put('pendingOffline', pending);
        }
      }

      ws.serializeAttachment({
        clientId,
        name,
        joinedAt: graceEntry?.joinedAt ?? now,
      } satisfies ClientMeta);

      let state = (await this.ctx.storage.get<RoomState>('state')) ?? null;
      const incoming = msg.state as Partial<RoomState> | undefined;
      if (!state && incoming && typeof incoming.bookTitle === 'string') {
        state = {
          seq: 1,
          bookTitle: incoming.bookTitle,
          totalDurationMs: Number(incoming.totalDurationMs ?? 0),
          playing: Boolean(incoming.playing),
          globalPositionMs: Number(incoming.globalPositionMs ?? 0),
          speed: Number(incoming.speed ?? 1.0),
          chapterIndex:
            incoming.chapterIndex == null ? null : Number(incoming.chapterIndex),
          chapterTitle: incoming.chapterTitle ?? null,
          positionInChapterMs:
            incoming.positionInChapterMs == null
              ? null
              : Number(incoming.positionInChapterMs),
          updatedById: clientId,
          updatedByName: name,
          actionLabel: `${name} started room`,
          serverTimeMs: now,
        };
        await this.ctx.storage.put('state', state);
      }

      const members = this.getRosterWithPending(pending);
      ws.send(
        JSON.stringify({
          type: 'welcome',
          clientId,
          memberCount: members.length,
          members,
          state,
          serverTimeMs: now,
        }),
      );
      this.broadcast(
        {
          type: 'presence',
          memberCount: members.length,
          members,
          message: wasGraceReconnect ? null : `${name} joined`,
          serverTimeMs: now,
        },
        ws,
      );
      return;
    }

    if (type === 'update_state' || type === 'heartbeat') {
      const meta = (ws.deserializeAttachment() as ClientMeta | null) ?? {
        clientId: String(msg.clientId ?? ''),
        name: String(msg.name ?? 'Listener'),
        joinedAt: now,
      };
      const incoming = msg.state as Partial<RoomState> | undefined;
      if (!incoming || typeof incoming.bookTitle !== 'string') return;

      const prev = (await this.ctx.storage.get<RoomState>('state')) ?? null;
      const isHeartbeat = type === 'heartbeat';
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
      ws.send(
        JSON.stringify({
          type: 'ack',
          seq: nextState.seq,
          serverTimeMs: now,
        }),
      );
      return;
    }

    if (type === 'leave') {
      const meta = ws.deserializeAttachment() as ClientMeta | null;
      if (meta) {
        ws.serializeAttachment({ ...meta, left: true } satisfies ClientMeta);
      }
      ws.close(1000, 'Left room');
      const pending =
        (await this.ctx.storage.get<PendingOfflineMap>('pendingOffline')) ?? {};
      if (meta?.clientId && pending[meta.clientId]) {
        delete pending[meta.clientId];
        if (Object.keys(pending).length === 0) {
          await this.ctx.storage.delete('pendingOffline');
        } else {
          await this.ctx.storage.put('pendingOffline', pending);
        }
      }
      const members = this.getRosterWithPending(pending, ws);
      if (this.getMembers(ws).length === 0 && Object.keys(pending).length === 0) {
        await this.ctx.storage.deleteAll();
      } else {
        this.broadcast(
          {
            type: 'presence',
            memberCount: members.length,
            members,
            message: meta ? `${meta.name} left` : 'Listener left',
            serverTimeMs: now,
          },
          ws,
        );
      }
    }
  }

  async webSocketClose(ws: WebSocket): Promise<void> {
    const meta = ws.deserializeAttachment() as ClientMeta | null;
    if (!meta?.clientId || meta.left) {
      const pending =
        (await this.ctx.storage.get<PendingOfflineMap>('pendingOffline')) ?? {};
      if (this.getMembers(ws).length === 0 && Object.keys(pending).length === 0) {
        await this.ctx.storage.deleteAll();
      }
      return;
    }
    const members = this.getMembers(ws);
    // Ignore old socket close when a newer socket with the same clientId is already open.
    if (members.some((m) => m.clientId === meta.clientId)) {
      return;
    }
    const now = Date.now();
    const pending =
      (await this.ctx.storage.get<PendingOfflineMap>('pendingOffline')) ?? {};
    pending[meta.clientId] = {
      name: meta.name,
      joinedAt: meta.joinedAt,
      deadlineMs: now + RECONNECT_GRACE_MS,
    };
    await this.ctx.storage.put('pendingOffline', pending);
    const earliest = Math.min(...Object.values(pending).map((p) => p.deadlineMs));
    await this.ctx.storage.setAlarm(earliest);
    const roster = this.getRosterWithPending(pending, ws);
    if (members.length > 0) {
      this.broadcast({
        type: 'presence',
        memberCount: roster.length,
        members: roster,
        message: null,
        serverTimeMs: now,
      });
    }
  }

  async alarm(): Promise<void> {
    const now = Date.now();
    const pending =
      (await this.ctx.storage.get<PendingOfflineMap>('pendingOffline')) ?? {};
    const expired: Array<{ clientId: string; name: string }> = [];
    const remaining: PendingOfflineMap = {};

    for (const [id, entry] of Object.entries(pending)) {
      if (entry.deadlineMs <= now) {
        expired.push({ clientId: id, name: entry.name });
      } else {
        remaining[id] = entry;
      }
    }

    const remainingEntries = Object.values(remaining);
    if (remainingEntries.length === 0) {
      await this.ctx.storage.delete('pendingOffline');
    } else {
      await this.ctx.storage.put('pendingOffline', remaining);
      const earliest = Math.min(...remainingEntries.map((p) => p.deadlineMs));
      await this.ctx.storage.setAlarm(earliest);
    }

    const activeMembers = this.getMembers();
    if (activeMembers.length === 0 && remainingEntries.length === 0) {
      await this.ctx.storage.deleteAll();
      return;
    }

    const roster = this.getRosterWithPending(remaining);
    for (const item of expired) {
      this.broadcast({
        type: 'presence',
        memberCount: roster.length,
        members: roster,
        message: `${item.name} disconnected`,
        serverTimeMs: now,
      });
    }
  }

  async webSocketError(ws: WebSocket): Promise<void> {
    await this.webSocketClose(ws);
  }
}
