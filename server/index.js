const http = require('node:http');
const crypto = require('node:crypto');
const { URL } = require('node:url');
const config = require('./config');
const { createDatabase } = require('./db');
const { upgradeToWebSocket } = require('./ws');

const db = createDatabase();

// Catalogos validos (sincronizados com o cliente Godot)
const VALID_HAIR_STYLES = new Set(['spiky', 'long', 'ponytail', 'bob', 'bandana']);
const VALID_OUTFIT_STYLES = new Set(['adventurer', 'knight', 'mage', 'ranger']);
const HEX_COLOR_RE = /^#[0-9a-fA-F]{6}$/;

// Limites do mapa da floresta Tycoon (1440 x 1024 px)
const MAP_BOUNDS = { minX: 32, maxX: 1408, minY: 92, maxY: 988 };

// Estado em memoria dos jogadores conectados no mapa
const onlinePlayers = new Map(); // userId -> { ws, state }

function hashPassword(password) {
  const salt = crypto.randomBytes(16).toString('hex');
  const hash = crypto.scryptSync(password, salt, 64).toString('hex');
  return `${salt}:${hash}`;
}

function verifyPassword(password, stored) {
  const parts = String(stored || '').split(':');
  if (parts.length !== 2) return false;
  const [salt, originalHex] = parts;
  const derived = crypto.scryptSync(password, salt, 64);
  const original = Buffer.from(originalHex, 'hex');
  if (derived.length !== original.length) return false;
  return crypto.timingSafeEqual(derived, original);
}

function signToken(payload) {
  const data = Buffer.from(
    JSON.stringify({ ...payload, iat: Date.now() }),
    'utf8'
  ).toString('base64url');
  const sig = crypto
    .createHmac('sha256', config.SESSION_SECRET)
    .update(data)
    .digest('base64url');
  return `${data}.${sig}`;
}

function verifyToken(token) {
  if (!token || typeof token !== 'string') return null;
  const dot = token.indexOf('.');
  if (dot <= 0) return null;
  const data = token.slice(0, dot);
  const sig = token.slice(dot + 1);
  const expected = crypto
    .createHmac('sha256', config.SESSION_SECRET)
    .update(data)
    .digest('base64url');
  const sigBuf = Buffer.from(sig);
  const expBuf = Buffer.from(expected);
  if (sigBuf.length !== expBuf.length || !crypto.timingSafeEqual(sigBuf, expBuf)) {
    return null;
  }
  try {
    return JSON.parse(Buffer.from(data, 'base64url').toString('utf8'));
  } catch {
    return null;
  }
}

function setCorsHeaders(res) {
  res.setHeader('Access-Control-Allow-Origin', '*');
  res.setHeader('Access-Control-Allow-Methods', 'GET, POST, PUT, PATCH, DELETE, OPTIONS');
  res.setHeader('Access-Control-Allow-Headers', 'Content-Type, Authorization');
}

function sendJson(res, status, data) {
  setCorsHeaders(res);
  const body = JSON.stringify(data);
  res.writeHead(status, {
    'Content-Type': 'application/json; charset=utf-8',
    'Content-Length': Buffer.byteLength(body),
  });
  res.end(body);
}

function readJsonBody(req) {
  return new Promise((resolve, reject) => {
    let total = 0;
    const chunks = [];
    req.on('data', (chunk) => {
      total += chunk.length;
      if (total > 64 * 1024) {
        reject(new Error('Body too large'));
        req.destroy();
        return;
      }
      chunks.push(chunk);
    });
    req.on('end', () => {
      try {
        const raw = Buffer.concat(chunks).toString('utf8').trim();
        resolve(raw ? JSON.parse(raw) : {});
      } catch {
        reject(new Error('JSON invalido'));
      }
    });
    req.on('error', reject);
  });
}

function getAuthPayload(req) {
  const header = req.headers.authorization || '';
  if (!header.startsWith('Bearer ')) return null;
  return verifyToken(header.slice(7).trim());
}

function randomSpawnPosition() {
  const angle = Math.random() * Math.PI * 2;
  const dist = Math.random() * 26;
  return {
    x: Math.round(config.SPAWN_POINT.x + Math.cos(angle) * dist),
    y: Math.round(config.SPAWN_POINT.y + Math.sin(angle) * dist),
  };
}

function clamp(val, min, max) {
  return Math.max(min, Math.min(max, val));
}

function serializeCharacter(ch) {
  if (!ch) return null;
  return {
    id: ch.id,
    user_id: ch.user_id,
    name: ch.name,
    skin_color: ch.skin_color,
    hair_style: ch.hair_style,
    hair_color: ch.hair_color,
    outfit_style: ch.outfit_style,
    outfit_color: ch.outfit_color,
    pos_x: Number(ch.pos_x),
    pos_y: Number(ch.pos_y),
  };
}

function broadcast(payload, excludeUserId = null) {
  const text = JSON.stringify(payload);
  for (const [uid, entry] of onlinePlayers.entries()) {
    if (excludeUserId && uid === excludeUserId) continue;
    entry.ws.sendText(text);
  }
}

async function handleHttpRequest(req, res) {
  setCorsHeaders(res);

  if (req.method === 'OPTIONS') {
    res.writeHead(204);
    res.end();
    return;
  }

  const parsedUrl = new URL(req.url, `http://${req.headers.host || 'localhost'}`);
  const pathname = parsedUrl.pathname;

  try {
    if (req.method === 'GET' && pathname === '/health') {
      return sendJson(res, 200, {
        ok: true,
        db_provider: config.DB_PROVIDER,
        online_players: onlinePlayers.size,
        spawn_point: config.SPAWN_POINT,
      });
    }

    if (req.method === 'POST' && pathname === '/api/auth/register') {
      const body = await readJsonBody(req);
      const username = String(body.username || '').trim();
      const password = String(body.password || '');

      if (username.length < 3 || username.length > 20 || !/^[a-zA-Z0-9_.-]+$/.test(username)) {
        return sendJson(res, 400, {
          error: 'Usuario deve ter 3 a 20 caracteres (letras, numeros, _ ou .).',
        });
      }
      if (password.length < 4 || password.length > 64) {
        return sendJson(res, 400, {
          error: 'Senha deve ter pelo menos 4 caracteres.',
        });
      }

      const existing = await db.findUserByUsername(username);
      if (existing) {
        return sendJson(res, 409, { error: 'Este nome de usuario ja esta em uso.' });
      }

      const user = await db.createUser({
        username,
        passwordHash: hashPassword(password),
      });

      const token = signToken({ userId: user.id, username: user.username });
      return sendJson(res, 201, {
        token,
        user: { id: user.id, username: user.username },
        character: null,
      });
    }

    if (req.method === 'POST' && pathname === '/api/auth/login') {
      const body = await readJsonBody(req);
      const username = String(body.username || '').trim();
      const password = String(body.password || '');

      const user = await db.findUserByUsername(username);
      if (!user || !verifyPassword(password, user.password_hash)) {
        return sendJson(res, 401, { error: 'Usuario ou senha incorretos.' });
      }

      const character = await db.findCharacterByUserId(user.id);
      const token = signToken({ userId: user.id, username: user.username });
      return sendJson(res, 200, {
        token,
        user: { id: user.id, username: user.username },
        character: serializeCharacter(character),
      });
    }

    if (req.method === 'GET' && pathname === '/api/character/me') {
      const auth = getAuthPayload(req);
      if (!auth) return sendJson(res, 401, { error: 'Nao autenticado.' });

      const character = await db.findCharacterByUserId(auth.userId);
      return sendJson(res, 200, { character: serializeCharacter(character) });
    }

    if (req.method === 'POST' && pathname === '/api/character') {
      const auth = getAuthPayload(req);
      if (!auth) return sendJson(res, 401, { error: 'Nao autenticado.' });

      const user = await db.findUserById(auth.userId);
      if (!user) return sendJson(res, 401, { error: 'Conta nao encontrada.' });

      const existingChar = await db.findCharacterByUserId(auth.userId);
      if (existingChar) {
        return sendJson(res, 200, { character: serializeCharacter(existingChar) });
      }

      const body = await readJsonBody(req);
      const name = String(body.name || '').trim();
      const skinColor = String(body.skin_color || '#f4c6a0');
      const hairStyle = String(body.hair_style || 'spiky');
      const hairColor = String(body.hair_color || '#f0c850');
      const outfitStyle = String(body.outfit_style || 'adventurer');
      const outfitColor = String(body.outfit_color || '#3c78b4');

      if (name.length < 2 || name.length > 16) {
        return sendJson(res, 400, { error: 'Nome do personagem deve ter entre 2 e 16 caracteres.' });
      }
      if (!VALID_HAIR_STYLES.has(hairStyle)) {
        return sendJson(res, 400, { error: 'Estilo de cabelo invalido.' });
      }
      if (!VALID_OUTFIT_STYLES.has(outfitStyle)) {
        return sendJson(res, 400, { error: 'Estilo de roupa invalido.' });
      }
      if (!HEX_COLOR_RE.test(skinColor) || !HEX_COLOR_RE.test(hairColor) || !HEX_COLOR_RE.test(outfitColor)) {
        return sendJson(res, 400, { error: 'Cor invalida (use formato #RRGGBB).' });
      }

      const taken = await db.findCharacterByName(name);
      if (taken) {
        return sendJson(res, 409, { error: 'Ja existe um personagem com esse nome.' });
      }

      // Ja nasce dentro da area de spawn do mapa
      const spawn = randomSpawnPosition();
      const character = await db.createCharacter({
        userId: auth.userId,
        name,
        skinColor,
        hairStyle,
        hairColor,
        outfitStyle,
        outfitColor,
        posX: spawn.x,
        posY: spawn.y,
      });

      return sendJson(res, 201, { character: serializeCharacter(character) });
    }

    if (req.method === 'GET' && pathname === '/api/chat/history') {
      const messages = await db.getRecentChatMessages(40);
      return sendJson(res, 200, { messages });
    }

    return sendJson(res, 404, { error: 'Rota nao encontrada.' });
  } catch (err) {
    console.error('[HTTP Error]', err);
    return sendJson(res, 500, { error: err.message || 'Erro interno do servidor.' });
  }
}

async function attachPlayerSession(ws, token) {
  const auth = verifyToken(token);
  if (!auth) {
    ws.sendJson({ type: 'error', message: 'Token invalido ou expirado.' });
    ws.close(4001, 'Unauthorized');
    return null;
  }

  const character = await db.findCharacterByUserId(auth.userId);
  if (!character) {
    ws.sendJson({ type: 'error', message: 'Crie um personagem antes de entrar no mapa.' });
    ws.close(4002, 'Character required');
    return null;
  }

  // Se ja estava conectado, fecha a sessao anterior suavemente
  const prev = onlinePlayers.get(auth.userId);
  if (prev) {
    prev.ws.close(4003, 'Nova conexao aberta');
    onlinePlayers.delete(auth.userId);
  }

  const spawnX = clamp(Number(character.pos_x) || config.SPAWN_POINT.x, MAP_BOUNDS.minX, MAP_BOUNDS.maxX);
  const spawnY = clamp(Number(character.pos_y) || config.SPAWN_POINT.y, MAP_BOUNDS.minY, MAP_BOUNDS.maxY);

  const playerState = {
    user_id: auth.userId,
    name: character.name,
    skin_color: character.skin_color,
    hair_style: character.hair_style,
    hair_color: character.hair_color,
    outfit_style: character.outfit_style,
    outfit_color: character.outfit_color,
    x: spawnX,
    y: spawnY,
    dir: 'down',
    moving: false,
  };

  onlinePlayers.set(auth.userId, { ws, state: playerState });

  const others = [];
  for (const [uid, entry] of onlinePlayers.entries()) {
    if (uid !== auth.userId) others.push(entry.state);
  }

  const chatHistory = await db.getRecentChatMessages(40);
  ws.sendJson({
    type: 'welcome',
    self: playerState,
    players: others,
    chat_history: chatHistory,
    online_count: onlinePlayers.size,
  });

  broadcast(
    {
      type: 'player_joined',
      player: playerState,
      online_count: onlinePlayers.size,
    },
    auth.userId
  );

  console.log(`[WS] ${playerState.name} entrou na floresta (${onlinePlayers.size} online)`);
  return auth.userId;
}

const server = http.createServer(handleHttpRequest);

server.on('upgrade', (req, socket, head) => {
  const parsedUrl = new URL(req.url, `http://${req.headers.host || 'localhost'}`);
  if (parsedUrl.pathname !== '/ws') {
    socket.write('HTTP/1.1 404 Not Found\r\n\r\n');
    socket.destroy();
    return;
  }

  const ws = upgradeToWebSocket(req, socket, head);
  if (!ws) return;

  let currentUserId = null;
  let lastChatAt = 0;

  const queryToken = parsedUrl.searchParams.get('token');
  if (queryToken) {
    attachPlayerSession(ws, queryToken)
      .then((uid) => {
        currentUserId = uid;
      })
      .catch((err) => {
        console.error('[WS Auth Error]', err);
        ws.close(1011, 'Auth error');
      });
  }

  ws.on('message', async (rawText) => {
    let msg;
    try {
      msg = JSON.parse(rawText);
    } catch {
      return;
    }

    if (msg.type === 'auth' && !currentUserId) {
      try {
        currentUserId = await attachPlayerSession(ws, msg.token);
      } catch (err) {
        console.error('[WS Auth Error]', err);
        ws.close(1011, 'Auth error');
      }
      return;
    }

    if (msg.type === 'ping') {
      ws.sendJson({ type: 'pong', ts: Date.now() });
      return;
    }

    if (!currentUserId) return;
    const entry = onlinePlayers.get(currentUserId);
    if (!entry) return;

    if (msg.type === 'move') {
      const x = clamp(Number(msg.x) || entry.state.x, MAP_BOUNDS.minX, MAP_BOUNDS.maxX);
      const y = clamp(Number(msg.y) || entry.state.y, MAP_BOUNDS.minY, MAP_BOUNDS.maxY);
      const vx = clamp(Number(msg.vx) || 0, -200, 200);
      const vy = clamp(Number(msg.vy) || 0, -200, 200);
      const dir = ['down', 'up', 'left', 'right'].includes(msg.dir) ? msg.dir : entry.state.dir;
      const moving = Boolean(msg.moving);
      const seq = Number(msg.seq) || 0;

      entry.state.x = x;
      entry.state.y = y;
      entry.state.dir = dir;
      entry.state.moving = moving;

      broadcast(
        {
          type: 'player_moved',
          user_id: currentUserId,
          x,
          y,
          vx,
          vy,
          dir,
          moving,
          seq,
        },
        currentUserId
      );
      return;
    }

    if (msg.type === 'relay' && msg.event && msg.payload) {
      broadcast({ type: 'relay', event: msg.event, payload: msg.payload }, currentUserId);
      return;
    }

    if (msg.type === 'chat') {
      const now = Date.now();
      if (now - lastChatAt < 350) return; // anti-spam leve
      lastChatAt = now;

      const text = String(msg.message || '').replace(/\s+/g, ' ').trim().slice(0, 180);
      if (!text) return;

      try {
        const saved = await db.saveChatMessage({
          userId: currentUserId,
          characterName: entry.state.name,
          message: text,
        });
        broadcast({
          type: 'chat_message',
          id: saved.id,
          user_id: saved.user_id,
          character_name: saved.character_name,
          message: saved.message,
          created_at: saved.created_at,
        });
      } catch (err) {
        console.error('[Chat Save Error]', err);
      }
    }
  });

  ws.on('close', () => {
    if (!currentUserId) return;
    const entry = onlinePlayers.get(currentUserId);
    if (entry && entry.ws === ws) {
      const { x, y, name } = entry.state;
      onlinePlayers.delete(currentUserId);
      db.updateCharacterPosition(currentUserId, x, y).catch(() => {});
      broadcast({
        type: 'player_left',
        user_id: currentUserId,
        character_name: name,
        online_count: onlinePlayers.size,
      });
      console.log(`[WS] ${name} saiu da floresta (${onlinePlayers.size} online)`);
    }
  });
});

// Keepalive leve de WebSocket
setInterval(() => {
  for (const entry of onlinePlayers.values()) {
    entry.ws.ping();
  }
}, 25000).unref();

// Salva posicoes periodicamente no banco local/Supabase
setInterval(() => {
  for (const [uid, entry] of onlinePlayers.entries()) {
    db.updateCharacterPosition(uid, entry.state.x, entry.state.y).catch(() => {});
  }
}, 15000).unref();

server.listen(config.PORT, config.HOST, () => {
  console.log(`=================================================`);
  console.log(` Floresta Online Server rodando!`);
  console.log(` HTTP : http://127.0.0.1:${config.PORT}`);
  console.log(` WS   : ws://127.0.0.1:${config.PORT}/ws`);
  console.log(` DB   : ${config.DB_PROVIDER}`);
  console.log(`=================================================`);
});
