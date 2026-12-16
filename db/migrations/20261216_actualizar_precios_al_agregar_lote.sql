-- Mantiene los precios del producto sincronizados con los del lote agregado.
-- Esto también cubre el primer lote de productos creados previamente sin stock.
create or replace function public.agregar_lote_stock(
  p_id_producto bigint,
  p_cantidad integer,
  p_precio_compra numeric,
  p_precio_venta numeric
)
returns void language plpgsql security definer set search_path = public as $$
begin
  if p_cantidad <= 0 or p_precio_compra < 0 or p_precio_venta < 0 then
    raise exception 'Los valores del lote no son válidos';
  end if;

  perform 1 from public."Productos" where "idProducto" = p_id_producto for update;
  if not found then raise exception 'Producto inexistente'; end if;

  insert into public."LotesStock" ("idProducto", "CantidadInicial", "CantidadDisponible", "PrecioCompra", "PrecioVenta")
  values (p_id_producto, p_cantidad, p_cantidad, p_precio_compra, p_precio_venta);

  update public."Productos"
  set "Stock" = (select coalesce(sum(l."CantidadDisponible"), 0) from public."LotesStock" l where l."idProducto" = p_id_producto),
      "PrecioCompra" = p_precio_compra,
      "PrecioVenta" = p_precio_venta
  where "idProducto" = p_id_producto;
end;
$$;

revoke execute on function public.agregar_lote_stock(bigint, integer, numeric, numeric) from public, anon;
grant execute on function public.agregar_lote_stock(bigint, integer, numeric, numeric) to authenticated;

notify pgrst, 'reload schema';
