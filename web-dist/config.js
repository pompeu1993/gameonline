// Configuracao do jogo no navegador (Vercel / Web)
// Modo "supabase": conecta o navegador DIRETAMENTE ao Supabase (Postgres RPC + Realtime Multiplayer),
// sem precisar hospedar nenhum servidor Node separado!
window.GAME_CONFIG = {
  mode: "supabase",
  supabaseUrl: "https://pcreesxwkfvknsgkmnju.supabase.co",
  // Cole abaixo a Publishable / Anon Key (Settings -> API no painel do Supabase):
  supabaseAnonKey: "",
  // Usado apenas se mudar mode para "local"
  localServerUrl: "http://127.0.0.1:3001"
};
