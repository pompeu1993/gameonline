-- ============================================================================
-- Floresta Online - Schema completo para Supabase (Browser / Vercel Online)
-- Execute no SQL Editor do projeto Supabase (pcreesxwkfvknsgkmnju)
-- ============================================================================

create extension if not exists pgcrypto;

-- 1. Tabelas principais
create table if not exists public.users (
  id uuid primary key default gen_random_uuid(),
  username text unique not null,
  password_hash text not null,
  created_at timestamptz not null default now()
);

create index if not exists idx_users_username_lower on public.users (lower(username));

create table if not exists public.sessions (
  token text primary key,
  user_id uuid not null references public.users(id) on delete cascade,
  created_at timestamptz not null default now()
);

create table if not exists public.characters (
  id uuid primary key default gen_random_uuid(),
  user_id uuid unique not null references public.users(id) on delete cascade,
  name text unique not null,
  skin_color text not null,
  hair_style text not null,
  hair_color text not null,
  outfit_style text not null,
  outfit_color text not null,
  pos_x double precision not null default 480,
  pos_y double precision not null default 360,
  created_at timestamptz not null default now()
);

create index if not exists idx_characters_name_lower on public.characters (lower(name));

create table if not exists public.chat_messages (
  id bigint generated always as identity primary key,
  user_id uuid not null references public.users(id) on delete cascade,
  character_name text not null,
  message text not null,
  created_at timestamptz not null default now()
);

create index if not exists idx_chat_messages_id_desc on public.chat_messages (id desc);

-- 2. RLS ativado (nenhuma leitura direta sem passar pelas RPCs seguras)
alter table public.users enable row level security;
alter table public.sessions enable row level security;
alter table public.characters enable row level security;
alter table public.chat_messages enable row level security;

-- 3. RPC: Cadastro Rapido (usuario + senha com hash bcrypt)
create or replace function public.rpc_register(p_username text, p_password text)
returns jsonb
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_user text := trim(coalesce(p_username, ''));
  v_pass text := coalesce(p_password, '');
  v_user_id uuid;
  v_token text;
begin
  if length(v_user) < 3 or length(v_user) > 20 or v_user !~ '^[a-zA-Z0-9_.-]+$' then
    return jsonb_build_object('ok', false, 'error', 'Usuario deve ter 3 a 20 caracteres (letras, numeros, _ ou .).');
  end if;

  if length(v_pass) < 4 or length(v_pass) > 64 then
    return jsonb_build_object('ok', false, 'error', 'Senha deve ter pelo menos 4 caracteres.');
  end if;

  if exists (select 1 from public.users where lower(username) = lower(v_user)) then
    return jsonb_build_object('ok', false, 'error', 'Este nome de usuario ja esta em uso.');
  end if;

  insert into public.users (username, password_hash)
  values (v_user, crypt(v_pass, gen_salt('bf')))
  returning id into v_user_id;

  v_token := encode(gen_random_bytes(24), 'hex');
  insert into public.sessions (token, user_id) values (v_token, v_user_id);

  return jsonb_build_object(
    'ok', true,
    'token', v_token,
    'user', jsonb_build_object('id', v_user_id, 'username', v_user),
    'character', null
  );
end;
$$;

-- 4. RPC: Login
create or replace function public.rpc_login(p_username text, p_password text)
returns jsonb
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_user_rec record;
  v_char_rec record;
  v_token text;
  v_char_json jsonb := null;
begin
  select * into v_user_rec
  from public.users
  where lower(username) = lower(trim(coalesce(p_username, '')))
  limit 1;

  if not found or v_user_rec.password_hash <> crypt(coalesce(p_password, ''), v_user_rec.password_hash) then
    return jsonb_build_object('ok', false, 'error', 'Usuario ou senha incorretos.');
  end if;

  v_token := encode(gen_random_bytes(24), 'hex');
  insert into public.sessions (token, user_id) values (v_token, v_user_rec.id);

  select * into v_char_rec from public.characters where user_id = v_user_rec.id limit 1;
  if found then
    v_char_json := jsonb_build_object(
      'id', v_char_rec.id,
      'user_id', v_char_rec.user_id,
      'name', v_char_rec.name,
      'skin_color', v_char_rec.skin_color,
      'hair_style', v_char_rec.hair_style,
      'hair_color', v_char_rec.hair_color,
      'outfit_style', v_char_rec.outfit_style,
      'outfit_color', v_char_rec.outfit_color,
      'pos_x', v_char_rec.pos_x,
      'pos_y', v_char_rec.pos_y
    );
  end if;

  return jsonb_build_object(
    'ok', true,
    'token', v_token,
    'user', jsonb_build_object('id', v_user_rec.id, 'username', v_user_rec.username),
    'character', v_char_json
  );
end;
$$;

-- 5. RPC: Criacao Rapida de Personagem (ja spawna na Area de Spawn)
create or replace function public.rpc_create_character(
  p_token text,
  p_name text,
  p_skin_color text,
  p_hair_style text,
  p_hair_color text,
  p_outfit_style text,
  p_outfit_color text
)
returns jsonb
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_user_id uuid;
  v_name text := trim(coalesce(p_name, ''));
  v_char_rec record;
  v_angle double precision := random() * 6.28318530718;
  v_dist double precision := random() * 26.0;
  v_x double precision := round(480.0 + cos(v_angle) * v_dist);
  v_y double precision := round(360.0 + sin(v_angle) * v_dist);
begin
  select user_id into v_user_id from public.sessions where token = p_token limit 1;
  if not found then
    return jsonb_build_object('ok', false, 'error', 'Sessao invalida. Faca login novamente.');
  end if;

  select * into v_char_rec from public.characters where user_id = v_user_id limit 1;
  if found then
    return jsonb_build_object('ok', true, 'character', to_jsonb(v_char_rec));
  end if;

  if length(v_name) < 2 or length(v_name) > 16 then
    return jsonb_build_object('ok', false, 'error', 'Nome do personagem deve ter entre 2 e 16 caracteres.');
  end if;

  if p_hair_style not in ('spiky', 'long', 'ponytail', 'bob', 'bandana') then
    return jsonb_build_object('ok', false, 'error', 'Estilo de cabelo invalido.');
  end if;

  if p_outfit_style not in ('adventurer', 'knight', 'mage', 'ranger') then
    return jsonb_build_object('ok', false, 'error', 'Estilo de roupa invalido.');
  end if;

  if exists (select 1 from public.characters where lower(name) = lower(v_name)) then
    return jsonb_build_object('ok', false, 'error', 'Ja existe um personagem com esse nome.');
  end if;

  insert into public.characters (
    user_id, name, skin_color, hair_style, hair_color, outfit_style, outfit_color, pos_x, pos_y
  ) values (
    v_user_id, v_name, p_skin_color, p_hair_style, p_hair_color, p_outfit_style, p_outfit_color, v_x, v_y
  )
  returning * into v_char_rec;

  return jsonb_build_object(
    'ok', true,
    'character', jsonb_build_object(
      'id', v_char_rec.id,
      'user_id', v_char_rec.user_id,
      'name', v_char_rec.name,
      'skin_color', v_char_rec.skin_color,
      'hair_style', v_char_rec.hair_style,
      'hair_color', v_char_rec.hair_color,
      'outfit_style', v_char_rec.outfit_style,
      'outfit_color', v_char_rec.outfit_color,
      'pos_x', v_char_rec.pos_x,
      'pos_y', v_char_rec.pos_y
    )
  );
end;
$$;

-- 6. RPC: Salvar posicao do personagem
create or replace function public.rpc_update_position(p_token text, p_x double precision, p_y double precision)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_user_id uuid;
begin
  select user_id into v_user_id from public.sessions where token = p_token limit 1;
  if not found then
    return jsonb_build_object('ok', false);
  end if;

  update public.characters
  set pos_x = greatest(56.0, least(904.0, coalesce(p_x, 480.0))),
      pos_y = greatest(112.0, least(668.0, coalesce(p_y, 360.0)))
  where user_id = v_user_id;

  return jsonb_build_object('ok', true);
end;
$$;

-- 7. RPC: Enviar mensagem no Chat Global
create or replace function public.rpc_send_chat(p_token text, p_message text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_user_id uuid;
  v_char_name text;
  v_clean text := left(trim(regexp_replace(coalesce(p_message, ''), '\s+', ' ', 'g')), 180);
  v_row record;
begin
  if length(v_clean) = 0 then
    return jsonb_build_object('ok', false, 'error', 'Mensagem vazia.');
  end if;

  select s.user_id, c.name into v_user_id, v_char_name
  from public.sessions s
  join public.characters c on c.user_id = s.user_id
  where s.token = p_token
  limit 1;

  if not found then
    return jsonb_build_object('ok', false, 'error', 'Nao autenticado.');
  end if;

  insert into public.chat_messages (user_id, character_name, message)
  values (v_user_id, v_char_name, v_clean)
  returning * into v_row;

  return jsonb_build_object(
    'ok', true,
    'message', jsonb_build_object(
      'id', v_row.id,
      'user_id', v_row.user_id,
      'character_name', v_row.character_name,
      'message', v_row.message,
      'created_at', v_row.created_at
    )
  );
end;
$$;

-- 8. RPC: Historico recente do Chat Global
create or replace function public.rpc_get_chat_history(p_limit integer default 40)
returns jsonb
language sql
security definer
set search_path = public
as $$
  select jsonb_build_object(
    'ok', true,
    'messages', coalesce((
      select jsonb_agg(sub order by sub.id asc)
      from (
        select id, user_id, character_name, message, created_at
        from public.chat_messages
        order by id desc
        limit greatest(1, least(100, coalesce(p_limit, 40)))
      ) sub
    ), '[]'::jsonb)
  );
$$;

-- 9. Permissoes de execucao para o cliente Web (anon key publica)
grant execute on function public.rpc_register(text, text) to anon, authenticated;
grant execute on function public.rpc_login(text, text) to anon, authenticated;
grant execute on function public.rpc_create_character(text, text, text, text, text, text, text) to anon, authenticated;
grant execute on function public.rpc_update_position(text, double precision, double precision) to anon, authenticated;
grant execute on function public.rpc_send_chat(text, text) to anon, authenticated;
grant execute on function public.rpc_get_chat_history(integer) to anon, authenticated;
