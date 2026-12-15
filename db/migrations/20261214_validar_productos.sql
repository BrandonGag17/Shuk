-- Permite marcar productos como válidos o inválidos.
-- Los productos existentes quedan válidos para no cambiar el comportamiento.
alter table public."Productos"
  add column if not exists "Validado" boolean;

update public."Productos"
set "Validado" = true
where "Validado" is null;

alter table public."Productos"
  alter column "Validado" set default true;

alter table public."Productos"
  alter column "Validado" set not null;

notify pgrst, 'reload schema';
 