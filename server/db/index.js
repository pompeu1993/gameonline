const config = require('../config');
const { LocalSqliteAdapter } = require('./localSqliteAdapter');
const { SupabaseAdapter } = require('./supabaseAdapter');

function createDatabase() {
  if (config.DB_PROVIDER === 'supabase') {
    console.log('[DB] Usando Supabase:', config.SUPABASE_URL);
    return new SupabaseAdapter({
      url: config.SUPABASE_URL,
      serviceKey: config.SUPABASE_SERVICE_KEY,
    });
  }

  console.log('[DB] Usando SQLite local em:', config.SQLITE_PATH);
  return new LocalSqliteAdapter(config.SQLITE_PATH);
}

module.exports = { createDatabase };
