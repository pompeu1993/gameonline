const crypto = require('node:crypto');

class SupabaseAdapter {
  constructor({ url, serviceKey }) {
    if (!url || !serviceKey) {
      throw new Error('SUPABASE_URL e SUPABASE_SERVICE_KEY sao obrigatorios quando DB_PROVIDER=supabase.');
    }
    this.baseUrl = `${url.replace(/\/+$/, '')}/rest/v1`;
    this.serviceKey = serviceKey;
  }

  async _request(endpoint, { method = 'GET', body, prefer } = {}) {
    const headers = {
      apikey: this.serviceKey,
      Authorization: `Bearer ${this.serviceKey}`,
      'Content-Type': 'application/json',
    };
    if (prefer) headers.Prefer = prefer;

    const res = await fetch(`${this.baseUrl}${endpoint}`, {
      method,
      headers,
      body: body !== undefined ? JSON.stringify(body) : undefined,
    });

    const text = await res.text();
    const data = text ? JSON.parse(text) : null;
    if (!res.ok) {
      const msg = (data && (data.message || data.error_description || data.hint)) || `Supabase HTTP ${res.status}`;
      const err = new Error(msg);
      err.code = data && data.code;
      throw err;
    }
    return data;
  }

  async findUserByUsername(username) {
    const q = encodeURIComponent(username);
    const rows = await this._request(`/users?username=ilike.${q}&limit=1`);
    return rows && rows[0] ? rows[0] : null;
  }

  async findUserById(id) {
    const q = encodeURIComponent(id);
    const rows = await this._request(`/users?id=eq.${q}&limit=1`);
    return rows && rows[0] ? rows[0] : null;
  }

  async createUser({ username, passwordHash }) {
    const row = {
      id: crypto.randomUUID(),
      username,
      password_hash: passwordHash,
      created_at: new Date().toISOString(),
    };
    const rows = await this._request('/users', {
      method: 'POST',
      body: row,
      prefer: 'return=representation',
    });
    return rows[0];
  }

  async findCharacterByUserId(userId) {
    const q = encodeURIComponent(userId);
    const rows = await this._request(`/characters?user_id=eq.${q}&limit=1`);
    return rows && rows[0] ? rows[0] : null;
  }

  async findCharacterByName(name) {
    const q = encodeURIComponent(name);
    const rows = await this._request(`/characters?name=ilike.${q}&limit=1`);
    return rows && rows[0] ? rows[0] : null;
  }

  async createCharacter({
    userId,
    name,
    skinColor,
    hairStyle,
    hairColor,
    outfitStyle,
    outfitColor,
    posX,
    posY,
  }) {
    const row = {
      id: crypto.randomUUID(),
      user_id: userId,
      name,
      skin_color: skinColor,
      hair_style: hairStyle,
      hair_color: hairColor,
      outfit_style: outfitStyle,
      outfit_color: outfitColor,
      pos_x: posX,
      pos_y: posY,
      created_at: new Date().toISOString(),
    };
    const rows = await this._request('/characters', {
      method: 'POST',
      body: row,
      prefer: 'return=representation',
    });
    return rows[0];
  }

  async updateCharacterPosition(userId, posX, posY) {
    const q = encodeURIComponent(userId);
    await this._request(`/characters?user_id=eq.${q}`, {
      method: 'PATCH',
      body: { pos_x: posX, pos_y: posY },
    });
  }

  async saveChatMessage({ userId, characterName, message }) {
    const row = {
      user_id: userId,
      character_name: characterName,
      message,
      created_at: new Date().toISOString(),
    };
    const rows = await this._request('/chat_messages', {
      method: 'POST',
      body: row,
      prefer: 'return=representation',
    });
    return rows[0];
  }

  async getRecentChatMessages(limit = 40) {
    const rows = await this._request(`/chat_messages?order=id.desc&limit=${limit}`);
    return (rows || []).reverse();
  }
}

module.exports = { SupabaseAdapter };
