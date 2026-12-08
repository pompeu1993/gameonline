# Floresta Online (Godot 4.6 Web + Supabase Realtime + Vercel)

Jogo multiplayer 2D pixel-art leve feito em **Godot 4.6** (`GL Compatibility`), pronto para rodar **direto no navegador no Vercel** conectado **direto ao Supabase** (Postgres RPC + Realtime Presence/Broadcast) — **sem precisar hospedar servidor Node separado**!

Também mantém modo **Local** com SQLite embutido para testes offline na sua máquina.

---

## 1. Como colocar online no navegador (Vercel + Supabase)

### Passo A — Banco de Dados no Supabase
1. No projeto Supabase (`pcreesxwkfvknsgkmnju`), abra o **SQL Editor** e execute todo o script [`supabase/schema.sql`](./supabase/schema.sql).
2. Copie a **Publishable / Anon Key** do projeto (`Settings → API`) e cole em [`web-dist/config.js`](./web-dist/config.js):
   ```js
   window.GAME_CONFIG = {
     mode: "supabase",
     supabaseUrl: "https://pcreesxwkfvknsgkmnju.supabase.co",
     supabaseAnonKey: "SUA_ANON_KEY_AQUI",
     localServerUrl: "http://127.0.0.1:3001"
   };
   ```

### Passo B — Exportar para Web (se editar o projeto Godot)
1. Abra `godot-game/project.godot` no Godot 4.6.
2. **Project → Export...** → selecione **Web (Vercel)** → exporte para `web-dist/index.html`.
3. Faça `git push` e conecte o repositório no **Vercel** (`vercel.json` já aponta para `web-dist/`).

---

## 2. Como rodar localmente (SQLite local na máquina)

```bash
npm start
```

Depois abra `godot-game/project.godot` no Godot 4.6 e aperte **F5**.
- **WASD / Setas**: andar na floresta
- **Enter**: enviar mensagem no **Chat Global** (**Esc** para sair do chat)
