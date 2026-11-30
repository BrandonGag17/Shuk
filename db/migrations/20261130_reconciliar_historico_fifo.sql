-- Reconcilia el histórico de todos los productos sin cambiar el stock disponible.
-- Objetivo por producto: CantidadInicial total = Disponible total + Ventas vigentes.
-- La diferencia de ventas históricas permitidas sin stock se agrega al lote FIFO más antiguo.
-- No toca ventas canceladas ni modifica CantidadDisponible.

with totales as (
  select
    p."idProducto",
    coalesce((select sum(l."CantidadDisponible")
              from public."LotesStock" l
              where l."idProducto" = p."idProducto"), 0)::bigint as disponibles,
    coalesce((select sum(l."CantidadInicial")
              from public."LotesStock" l
              where l."idProducto" = p."idProducto"), 0)::bigint as iniciales,
    coalesce((select sum(d."CantidadUnidades")
              from public."DetalleVentas" d
              join public."Ventas" v on v."idVenta" = d."idVenta"
              where d."idProducto" = p."idProducto"
                and v.estado <> 'cancelada'), 0)::bigint as vendidas
  from public."Productos" p
), ajustes as (
  select
    "idProducto",
    greatest(disponibles + vendidas - iniciales, 0) as diferencia
  from totales
  where disponibles + vendidas >= iniciales
), lote_objetivo as (
  select distinct on (a."idProducto")
    a."idProducto",
    l."idLote",
    a.diferencia
  from ajustes a
  join public."LotesStock" l on l."idProducto" = a."idProducto"
  where a.diferencia > 0
  order by a."idProducto", l."fechaIngreso", l."idLote"
)
update public."LotesStock" l
set "CantidadInicial" = l."CantidadInicial" + o.diferencia
from lote_objetivo o
where l."idLote" = o."idLote";

-- Garantiza que el campo visible sea siempre la suma física real.
update public."Productos" p
set "Stock" = coalesce((
  select sum(l."CantidadDisponible")
  from public."LotesStock" l
  where l."idProducto" = p."idProducto"
), 0);

notify pgrst, 'reload schema';
