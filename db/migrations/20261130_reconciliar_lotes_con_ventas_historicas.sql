-- Auditoría segura del histórico FIFO.
-- No modifica CantidadInicial ni inventa stock físico.
-- Ejecutar en el SQL Editor de Supabase.

select
  p."idProducto",
  p."Nombre",
  p."Stock" as stock_visible,
  coalesce((select sum(l."CantidadInicial")
            from public."LotesStock" l
            where l."idProducto" = p."idProducto"), 0) as lotes_iniciales,
  coalesce((select sum(l."CantidadDisponible")
            from public."LotesStock" l
            where l."idProducto" = p."idProducto"), 0) as lotes_disponibles,
  coalesce((select sum(d."CantidadUnidades")
            from public."DetalleVentas" d
            join public."Ventas" v on v."idVenta" = d."idVenta"
            where d."idProducto" = p."idProducto"
              and v.estado <> 'cancelada'), 0) as unidades_vendidas,
  coalesce((select sum(c."Cantidad")
            from public."ConsumosLote" c
            join public."DetalleVentas" d on d."idDetalle" = c."idDetalle"
            join public."Ventas" v on v."idVenta" = d."idVenta"
            where d."idProducto" = p."idProducto"
              and v.estado <> 'cancelada'
              and coalesce(c."AfectaStock", true)), 0) as unidades_consumidas_fisicamente
from public."Productos" p
where p."idProducto" = 1511;
