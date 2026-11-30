-- Recalcula el FIFO histórico de TODOS los productos.
-- Restablece cada lote a su CantidadInicial y vuelve a consumir las ventas
-- vigentes en orden cronológico de venta y desde el lote FIFO más antiguo.
-- No elimina ventas, cambia precios ni modifica CantidadInicial.

do $recalcular$
declare
  v_producto record;
  v_detalle record;
  v_lote record;
  v_pendiente integer;
  v_tomar integer;
begin
  for v_producto in
    select "idProducto"
    from public."Productos"
    for update
  loop
    -- 1. Restaurar el stock físico desde el total histórico registrado.
    update public."LotesStock"
    set "CantidadDisponible" = "CantidadInicial"
    where "idProducto" = v_producto."idProducto";

    -- 2. Rehacer la auditoría física de las ventas activas/modificadas.
    delete from public."ConsumosLote" c
    using public."DetalleVentas" d
    where c."idDetalle" = d."idDetalle"
      and d."idProducto" = v_producto."idProducto";

    for v_detalle in
      select d."idDetalle", d."CantidadUnidades", d.owner_id
      from public."DetalleVentas" d
      join public."Ventas" v on v."idVenta" = d."idVenta"
      where d."idProducto" = v_producto."idProducto"
        and v.estado <> 'cancelada'
      order by v.fecha, v."idVenta", d."idDetalle"
    loop
      v_pendiente := v_detalle."CantidadUnidades";

      for v_lote in
        select *
        from public."LotesStock"
        where "idProducto" = v_producto."idProducto"
          and "CantidadDisponible" > 0
        order by "fechaIngreso", "idLote"
        for update
      loop
        exit when v_pendiente = 0;

        v_tomar := least(v_pendiente, v_lote."CantidadDisponible");

        update public."LotesStock"
        set "CantidadDisponible" = "CantidadDisponible" - v_tomar
        where "idLote" = v_lote."idLote";

        insert into public."ConsumosLote" (
          "idDetalle", "idLote", "Cantidad", "CostoUnitario", "AfectaStock", owner_id
        )
        values (
          v_detalle."idDetalle",
          v_lote."idLote",
          v_tomar,
          v_lote."PrecioCompra",
          true,
          v_detalle.owner_id
        );

        v_pendiente := v_pendiente - v_tomar;
      end loop;
    end loop;

    -- 3. Productos.Stock pasa a representar exactamente la suma física de lotes.
    update public."Productos"
    set "Stock" = coalesce((
      select sum(l."CantidadDisponible")
      from public."LotesStock" l
      where l."idProducto" = v_producto."idProducto"
    ), 0)
    where "idProducto" = v_producto."idProducto";
  end loop;
end
$recalcular$;

-- Auditoría final: debe quedar vacía para todas las ventas vigentes.
-- Si aparece una fila, esa diferencia corresponde a ventas mayores al stock
-- histórico registrado y debe revisarse antes de permitir cualquier venta futura.
do $$
declare
  v_error text;
begin
  select string_agg(p."idProducto"::text || ':' || p."Nombre", ', ')
  into v_error
  from public."Productos" p
  where coalesce((
    select sum(d."CantidadUnidades")
    from public."DetalleVentas" d
    join public."Ventas" v on v."idVenta" = d."idVenta"
    where d."idProducto" = p."idProducto"
      and v.estado <> 'cancelada'
  ), 0)
  > coalesce((
    select sum(l."CantidadInicial")
    from public."LotesStock" l
    where l."idProducto" = p."idProducto"
  ), 0);

  if v_error is not null then
    raise notice 'Productos con ventas históricas mayores al stock inicial registrado: %', v_error;
  end if;
end
$$;

notify pgrst, 'reload schema';
