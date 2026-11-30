-- Bloquea definitivamente ventas y modificaciones que excedan el stock físico.
-- No modifica ventas históricas ni inventa unidades iniciales.

-- Mantiene consistentes los campos visibles sin ajustar lotes históricos.
update public."Productos" p
set "Stock" = coalesce((
  select sum(l."CantidadDisponible")
  from public."LotesStock" l
  where l."idProducto" = p."idProducto"
), 0);

-- La RPC de registro siempre exige stock físico, aunque reciba true por una llamada antigua.
create or replace function public.registrar_venta_fifo(
  p_id_cliente bigint,
  p_renglones jsonb,
  p_permitir_sin_stock boolean default false
)
returns bigint language plpgsql security definer set search_path = public as $$
declare
  v_venta bigint;
  v_detalle bigint;
  v_renglon jsonb;
  v_nombre text;
  v_producto bigint;
  v_pendiente integer;
  v_stock_fisico integer;
  v_tomar integer;
  v_total numeric := 0;
  v_lote record;
  v_primer_lote record;
begin
  if jsonb_typeof(p_renglones) <> 'array' or jsonb_array_length(p_renglones) = 0 then
    raise exception 'La venta debe incluir productos';
  end if;

  perform 1 from public."Clientes" where "idCliente" = p_id_cliente for update;
  if not found then raise exception 'Cliente inexistente'; end if;

  insert into public."Ventas" ("idCliente", fecha, estado, total)
  values (p_id_cliente, now(), 'activa', 0)
  returning "idVenta" into v_venta;

  for v_renglon in select * from jsonb_array_elements(p_renglones) loop
    v_producto := (v_renglon->>'idProducto')::bigint;
    v_pendiente := (v_renglon->>'cantidad')::integer;

    if v_pendiente <= 0 or (v_renglon->>'precioVenta')::numeric < 0 then
      raise exception 'Renglón de venta inválido';
    end if;

    select "Nombre" into v_nombre
    from public."Productos"
    where "idProducto" = v_producto;
    if not found then raise exception 'Producto inexistente'; end if;

    select coalesce(sum("CantidadDisponible"), 0)::integer into v_stock_fisico
    from public."LotesStock"
    where "idProducto" = v_producto;

    if v_pendiente > v_stock_fisico then
      raise exception 'No hay stock suficiente para %. Disponible: %, solicitado: %', v_nombre, v_stock_fisico, v_pendiente;
    end if;

    insert into public."DetalleVentas" ("idVenta", "idProducto", "CantidadUnidades", "PrecioVentaUnitario")
    values (v_venta, v_producto, v_pendiente, (v_renglon->>'precioVenta')::numeric)
    returning "idDetalle" into v_detalle;

    for v_lote in
      select * from public."LotesStock"
      where "idProducto" = v_producto and "CantidadDisponible" > 0
      order by "fechaIngreso", "idLote" for update
    loop
      exit when v_pendiente = 0;
      v_tomar := least(v_pendiente, v_lote."CantidadDisponible");
      update public."LotesStock"
      set "CantidadDisponible" = "CantidadDisponible" - v_tomar
      where "idLote" = v_lote."idLote";
      insert into public."ConsumosLote" ("idDetalle", "idLote", "Cantidad", "CostoUnitario", "AfectaStock")
      values (v_detalle, v_lote."idLote", v_tomar, v_lote."PrecioCompra", true);
      v_pendiente := v_pendiente - v_tomar;
    end loop;

    update public."Productos"
    set "Stock" = (select coalesce(sum(l."CantidadDisponible"), 0)
                   from public."LotesStock" l where l."idProducto" = v_producto)
    where "idProducto" = v_producto;

    v_total := v_total + (v_renglon->>'cantidad')::integer * (v_renglon->>'precioVenta')::numeric;
  end loop;

  update public."Ventas" set total = v_total where "idVenta" = v_venta;
  return v_venta;
end;
$$;

revoke execute on function public.registrar_venta_fifo(bigint, jsonb, boolean) from public, anon;
grant execute on function public.registrar_venta_fifo(bigint, jsonb, boolean) to authenticated;

-- Evita que una venta nunca vuelva a consumir por encima del stock disponible al editarla.
create or replace function public.actualizar_venta_fifo(
  p_id_venta bigint,
  p_estado text,
  p_renglones jsonb
)
returns void language plpgsql security definer set search_path = public as $$
declare
  v_estado_anterior text;
  v_consumo record;
  v_renglon jsonb;
  v_lote record;
  v_detalle bigint;
  v_pendiente integer;
  v_tomar integer;
  v_producto bigint;
  v_stock_fisico integer;
  v_productos bigint[] := array[]::bigint[];
  v_total numeric := 0;
begin
  if p_estado not in ('activa', 'modificada', 'cancelada') then
    raise exception 'Estado de venta inválido';
  end if;
  if jsonb_typeof(p_renglones) <> 'array' or jsonb_array_length(p_renglones) = 0 then
    raise exception 'La venta debe incluir productos';
  end if;

  select estado into v_estado_anterior
  from public."Ventas" where "idVenta" = p_id_venta for update;
  if not found then raise exception 'Venta inexistente'; end if;

  if v_estado_anterior <> 'cancelada' then
    for v_consumo in
      select c."idLote", c."Cantidad", l."idProducto", coalesce(c."AfectaStock", true) as afecta_stock
      from public."ConsumosLote" c
      join public."LotesStock" l on l."idLote" = c."idLote"
      join public."DetalleVentas" d on d."idDetalle" = c."idDetalle"
      where d."idVenta" = p_id_venta
      for update of l
    loop
      v_productos := array_append(v_productos, v_consumo."idProducto");
      if v_consumo.afecta_stock then
        update public."LotesStock"
        set "CantidadDisponible" = "CantidadDisponible" + v_consumo."Cantidad"
        where "idLote" = v_consumo."idLote";
      end if;
    end loop;
  end if;

  for v_producto in select distinct "idProducto" from public."DetalleVentas" where "idVenta" = p_id_venta loop
    v_productos := array_append(v_productos, v_producto);
  end loop;
  delete from public."DetalleVentas" where "idVenta" = p_id_venta;

  for v_renglon in select * from jsonb_array_elements(p_renglones) loop
    v_producto := (v_renglon->>'idProducto')::bigint;
    v_pendiente := (v_renglon->>'cantidad')::integer;
    if v_pendiente <= 0 or (v_renglon->>'precioVenta')::numeric < 0 then
      raise exception 'Renglón de venta inválido';
    end if;

    perform 1 from public."Productos" where "idProducto" = v_producto for update;
    if not found then raise exception 'Producto inexistente'; end if;

    insert into public."DetalleVentas" ("idVenta", "idProducto", "CantidadUnidades", "PrecioVentaUnitario")
    values (p_id_venta, v_producto, v_pendiente, (v_renglon->>'precioVenta')::numeric)
    returning "idDetalle" into v_detalle;
    v_productos := array_append(v_productos, v_producto);
    v_total := v_total + v_pendiente * (v_renglon->>'precioVenta')::numeric;

    if p_estado <> 'cancelada' then
      select coalesce(sum("CantidadDisponible"), 0)::integer into v_stock_fisico
      from public."LotesStock" where "idProducto" = v_producto;
      if v_pendiente > v_stock_fisico then
        raise exception 'No hay stock suficiente para el producto %. Disponible: %, solicitado: %', v_producto, v_stock_fisico, v_pendiente;
      end if;

      for v_lote in
        select * from public."LotesStock"
        where "idProducto" = v_producto and "CantidadDisponible" > 0
        order by "fechaIngreso", "idLote" for update
      loop
        exit when v_pendiente = 0;
        v_tomar := least(v_pendiente, v_lote."CantidadDisponible");
        update public."LotesStock"
        set "CantidadDisponible" = "CantidadDisponible" - v_tomar
        where "idLote" = v_lote."idLote";
        insert into public."ConsumosLote" ("idDetalle", "idLote", "Cantidad", "CostoUnitario", "AfectaStock")
        values (v_detalle, v_lote."idLote", v_tomar, v_lote."PrecioCompra", true);
        v_pendiente := v_pendiente - v_tomar;
      end loop;
    end if;
  end loop;

  for v_producto in select distinct unnest(v_productos) loop
    update public."Productos"
    set "Stock" = (select coalesce(sum(l."CantidadDisponible"), 0)
                   from public."LotesStock" l where l."idProducto" = v_producto)
    where "idProducto" = v_producto;
  end loop;

  update public."Ventas" set estado = p_estado, total = v_total where "idVenta" = p_id_venta;
end;
$$;

revoke execute on function public.actualizar_venta_fifo(bigint, text, jsonb) from public, anon;
grant execute on function public.actualizar_venta_fifo(bigint, text, jsonb) to authenticated;

notify pgrst, 'reload schema';
