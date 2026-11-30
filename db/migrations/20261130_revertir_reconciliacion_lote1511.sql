-- Archivo deprecado: no volver a ajustar lotes con valores fijos.
-- La auditoría real se obtiene con:
-- select * from public.auditar_stock_fifo();

update public."Productos" p
set "Stock" = coalesce((
  select sum(l."CantidadDisponible")
  from public."LotesStock" l
  where l."idProducto" = p."idProducto"
), 0)
where p.owner_id = auth.uid();
