-- Reconciliación definitiva de stock y auditoría de diferencias FIFO.
-- Ejecutar una sola vez en el SQL Editor de Supabase.

-- Corrige lotes cuyo contador inicial quedó por debajo de las unidades disponibles.
update public."LotesStock"
set "CantidadInicial" = "CantidadDisponible"
where "CantidadDisponible" >= 0
  and "CantidadInicial" < "CantidadDisponible";

-- Repara CantidadInicial en cada lote: disponibles + consumidas físicamente.
-- Esto evita que ventas correctas hagan aparecer históricos iniciales falsos.
update public."LotesStock" l
set "CantidadInicial" = l."CantidadDisponible" + coalesce((
  select sum(c."Cantidad")::bigint
  from public."ConsumosLote" c
  join public."DetalleVentas" d on d."idDetalle" = c."idDetalle"
  join public."Ventas" v on v."idVenta" = d."idVenta"
  where c."idLote" = l."idLote"
    and v.estado <> 'cancelada'
    and coalesce(c."AfectaStock", true)
), 0)
where l."CantidadDisponible" >= 0;

-- El stock visible siempre debe ser exactamente la suma física de los lotes.
update public."Productos" p
set "Stock" = coalesce((
  select sum(l."CantidadDisponible")
  from public."LotesStock" l
  where l."idProducto" = p."idProducto"
), 0);

drop function if exists public.auditar_stock_fifo();

create or replace function public.auditar_stock_fifo()
returns table (
  id_producto bigint,
  nombre text,
  stock_producto integer,
  stock_lotes integer,
  unidades_vendidas bigint,
  unidades_consumidas_fisicamente bigint,
  unidades_vendidas_sin_stock bigint,
  suma_lotes_inicial bigint,
  suma_lotes_disponible bigint,
  diferencia_stock_lotes bigint
) language sql security definer set search_path = public as $$
  select
    p."idProducto" as id_producto,
    p."Nombre" as nombre,
    coalesce(p."Stock", 0)::integer as stock_producto,
    coalesce((select sum(l."CantidadDisponible")::integer
              from public."LotesStock" l
              where l."idProducto" = p."idProducto"), 0) as stock_lotes,
    coalesce((select sum(d."CantidadUnidades")::bigint
              from public."DetalleVentas" d
              join public."Ventas" v on v."idVenta" = d."idVenta"
              where d."idProducto" = p."idProducto"
                and v.estado <> 'cancelada'), 0) as unidades_vendidas,
    coalesce((select sum(c."Cantidad")::bigint
              from public."ConsumosLote" c
              join public."DetalleVentas" d on d."idDetalle" = c."idDetalle"
              join public."Ventas" v on v."idVenta" = d."idVenta"
              where d."idProducto" = p."idProducto"
                and v.estado <> 'cancelada'
                and coalesce(c."AfectaStock", true)), 0) as unidades_consumidas_fisicamente,
    coalesce((select sum(d."CantidadUnidades")::bigint
              from public."DetalleVentas" d
              join public."Ventas" v on v."idVenta" = d."idVenta"
              where d."idProducto" = p."idProducto"
                and v.estado <> 'cancelada'), 0)
    - coalesce((select sum(c."Cantidad")::bigint
              from public."ConsumosLote" c
              join public."DetalleVentas" d on d."idDetalle" = c."idDetalle"
              join public."Ventas" v on v."idVenta" = d."idVenta"
              where d."idProducto" = p."idProducto"
                and v.estado <> 'cancelada'
                and coalesce(c."AfectaStock", true)), 0)
      as unidades_vendidas_sin_stock,
    coalesce((select sum(l."CantidadInicial")::bigint
              from public."LotesStock" l
              where l."idProducto" = p."idProducto"), 0) as suma_lotes_inicial,
    coalesce((select sum(l."CantidadDisponible")::bigint
              from public."LotesStock" l
              where l."idProducto" = p."idProducto"), 0) as suma_lotes_disponible,
    coalesce(p."Stock", 0)::bigint
      - coalesce((select sum(l."CantidadDisponible")::bigint
                  from public."LotesStock" l
                  where l."idProducto" = p."idProducto"), 0)
      as diferencia_stock_lotes
  from public."Productos" p
  where p.owner_id = auth.uid()
  order by p."Nombre";
$$;

revoke execute on function public.auditar_stock_fifo() from public, anon;
grant execute on function public.auditar_stock_fifo() to authenticated;
notify pgrst, 'reload schema';
