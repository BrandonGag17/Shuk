-- Configuración de contraseña de protección para cada usuario.
-- La contraseña real nunca se guarda: solo se almacena su hash con salt.

create table if not exists public.password_protection (
  user_id uuid primary key references auth.users(id) on delete cascade,
  password_hash text not null,
  salt text not null,
  enabled boolean not null default true,
  updated_at timestamptz not null default now()
);

alter table public.password_protection
  add column if not exists password_hash text,
  add column if not exists salt text,
  add column if not exists enabled boolean default true,
  add column if not exists updated_at timestamptz default now();

alter table public.password_protection
  alter column enabled set default true,
  alter column enabled set not null,
  alter column updated_at set default now(),
  alter column updated_at set not null;

alter table public.password_protection enable row level security;
alter table public.password_protection force row level security;

drop policy if exists password_protection_por_usuario on public.password_protection;
create policy password_protection_por_usuarioentr
  on public.password_protection
  for all
  to authenticated
  using (user_id = (select auth.uid()))
  with check (user_id = (select auth.uid()));

revoke all on public.password_protection from public, anon;
grant select, insert, update, delete on public.password_protection to authenticated;

notify pgrst, 'reload schema';
