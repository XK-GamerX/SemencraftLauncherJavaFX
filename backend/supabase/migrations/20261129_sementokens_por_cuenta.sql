-- Sementokens de la cuenta (los mismos en cualquier mundo o servidor) y pases del juego.
-- Aplicado el 29-11-2026. Lo usan las acciones gameTicket, gameAuth y tokensApply de sc-api.
create table if not exists public.sementokens (
  user_id uuid primary key references public.app_users(id) on delete cascade,
  balance integer not null default 0 check (balance >= 0),
  updated_at timestamptz not null default now()
);

create table if not exists public.sementoken_log (
  id bigserial primary key,
  user_id uuid references public.app_users(id) on delete cascade,
  delta integer not null,
  balance_after integer not null,
  reason text,
  source text,
  created_at timestamptz not null default now()
);
create index if not exists sementoken_log_user_idx on public.sementoken_log(user_id, created_at desc);

-- Pase que el launcher le da a Minecraft: identifica la cuenta en el mod, pero no sirve para nada mas.
create table if not exists public.game_tickets (
  token_hash text primary key,
  user_id uuid not null references public.app_users(id) on delete cascade,
  created_at timestamptz not null default now(),
  expires_at timestamptz not null
);
create index if not exists game_tickets_user_idx on public.game_tickets(user_id);

alter table public.sementokens enable row level security;
alter table public.sementoken_log enable row level security;
alter table public.game_tickets enable row level security;
revoke all on public.sementokens, public.sementoken_log, public.game_tickets from anon, authenticated;
revoke all on sequence public.sementoken_log_id_seq from anon, authenticated;

-- Suma o resta de forma atomica (dos servidores a la vez no se pisan). Nunca baja de 0.
create or replace function public.sc_tokens_apply(p_user uuid, p_delta integer, p_reason text, p_source text)
returns integer language plpgsql security definer set search_path = public as $$
declare
  v_balance integer;
begin
  insert into public.sementokens (user_id, balance) values (p_user, greatest(0, p_delta))
  on conflict (user_id) do update
    set balance = greatest(0, least(2000000000::bigint, public.sementokens.balance::bigint + p_delta))::integer,
        updated_at = now()
  returning balance into v_balance;
  insert into public.sementoken_log (user_id, delta, balance_after, reason, source)
  values (p_user, p_delta, v_balance, left(coalesce(p_reason, ''), 120), left(coalesce(p_source, ''), 120));
  return v_balance;
end $$;
revoke all on function public.sc_tokens_apply(uuid, integer, text, text) from public, anon, authenticated;

-- La limpieza tambien borra los pases vencidos.
create or replace function public.sc_cleanup()
returns void language sql security definer set search_path = public as $$
  delete from public.teams where founder_user_id in (select id from public.app_users where is_test and expires_at < now());
  delete from public.app_users where is_test and expires_at < now();
  delete from public.app_sessions where expires_at < now();
  delete from public.game_tickets where expires_at < now();
  delete from public.auth_attempts where created_at < now() - interval '1 day';
$$;
revoke all on function public.sc_cleanup() from public;
