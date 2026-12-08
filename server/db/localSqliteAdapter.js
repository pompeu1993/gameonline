const fs = require('node:fs');
const path = require('node:path');
const crypto = require('node:crypto');
const { DatabaseSync } = require('node:sqlite');

class LocalSqliteAdapter {
  constructor(dbPath) {
    this.dbPath = dbPath;
    fs.mkdirSync(path.dirname(dbPath), { recursive: true });
    this.db = new DatabaseSync(dbPath);
    this.db.exec('PRAGMA journal_mode = WAL;');
    this.db.exec('PRAGMA foreign_keys = ON;');
    this._initSchema();
  }

  _initSchema() {
    this.db.exec(`
      CREATE TABLE IF NOT EXISTS users (
        id TEXT PRIMARY KEY,
        username TEXT UNIQUE NOT NULL,
        password_hash TEXT NOT NULL,
        created_at TEXT NOT NULL
      );

      CREATE TABLE IF NOT EXISTS characters (
        id TEXT PRIMARY KEY,
        user_id TEXT UNIQUE NOT NULL,
        name TEXT UNIQUE NOT NULL,
        skin_color TEXT NOT NULL,
        hair_style TEXT NOT NULL,
        hair_color TEXT NOT NULL,
        outfit_style TEXT NOT NULL,
        outfit_color TEXT NOT NULL,
        pos_x REAL NOT NULL,
        pos_y REAL NOT NULL,
        created_at TEXT NOT NULL,
        FOREIGN KEY (user_id) REFERENCES users(id) ON DELETE CASCADE
      );

      CREATE TABLE IF NOT EXISTS chat_messages (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        user_id TEXT NOT NULL,
        character_name TEXT NOT NULL,
        message TEXT NOT NULL,
        created_at TEXT NOT NULL
      );
    `);
  }

  async findUserByUsername(username) {
    const stmt = this.db.prepare('SELECT * FROM users WHERE lower(username) = lower(?) LIMIT 1');
    return stmt.get(username) || null;
  }

  async findUserById(id) {
    const stmt = this.db.prepare('SELECT * FROM users WHERE id = ? LIMIT 1');
    return stmt.get(id) || null;
  }

  async createUser({ username, passwordHash }) {
    const id = crypto.randomUUID();
    const createdAt = new Date().toISOString();
    const stmt = this.db.prepare(
      'INSERT INTO users (id, username, password_hash, created_at) VALUES (?, ?, ?, ?)'
    );
    stmt.run(id, username, passwordHash, createdAt);
    return { id, username, password_hash: passwordHash, created_at: createdAt };
  }

  async findCharacterByUserId(userId) {
    const stmt = this.db.prepare('SELECT * FROM characters WHERE user_id = ? LIMIT 1');
    return stmt.get(userId) || null;
  }

  async findCharacterByName(name) {
    const stmt = this.db.prepare('SELECT * FROM characters WHERE lower(name) = lower(?) LIMIT 1');
    return stmt.get(name) || null;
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
    const id = crypto.randomUUID();
    const createdAt = new Date().toISOString();
    const stmt = this.db.prepare(`
      INSERT INTO characters (
        id, user_id, name, skin_color, hair_style, hair_color,
        outfit_style, outfit_color, pos_x, pos_y, created_at
      ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
    `);
    stmt.run(
      id,
      userId,
      name,
      skinColor,
      hairStyle,
      hairColor,
      outfitStyle,
      outfitColor,
      posX,
      posY,
      createdAt
    );
    return this.findCharacterByUserId(userId);
  }

  async updateCharacterPosition(userId, posX, posY) {
    const stmt = this.db.prepare('UPDATE characters SET pos_x = ?, pos_y = ? WHERE user_id = ?');
    stmt.run(posX, posY, userId);
  }

  async saveChatMessage({ userId, characterName, message }) {
    const createdAt = new Date().toISOString();
    const stmt = this.db.prepare(
      'INSERT INTO chat_messages (user_id, character_name, message, created_at) VALUES (?, ?, ?, ?)'
    );
    const info = stmt.run(userId, characterName, message, createdAt);
    return {
      id: Number(info.lastInsertRowid),
      user_id: userId,
      character_name: characterName,
      message,
      created_at: createdAt,
    };
  }

  async getRecentChatMessages(limit = 40) {
    const stmt = this.db.prepare(
      'SELECT id, user_id, character_name, message, created_at FROM chat_messages ORDER BY id DESC LIMIT ?'
    );
    return stmt.all(limit).reverse();
  }
}

module.exports = { LocalSqliteAdapter };
