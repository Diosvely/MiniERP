-- =====================================================================
-- erp.export_page · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0148_public_export_api   →   la vigente es la de 0148_public_export_api
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.export_page(p_key text, p_entity text, p_company uuid DEFAULT NULL::uuid, p_year integer DEFAULT NULL::integer, p_cursor text DEFAULT NULL::text, p_limit integer DEFAULT 1000, p_modified_since timestamp with time zone DEFAULT NULL::timestamp with time zone)
 RETURNS json
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare a record; c erp.export_contract; v_error text; v_query text; v_after jsonb; v_from text; v_type text; v_cols text; v_keys text; v_where text[] := '{}';
  v_rows json[]; v_more boolean; v_n int; v_next text;
begin
  select * into a from erp.export_authorize(p_key, 'page', coalesce(p_entity, ''), p_company);
  if a.error is not null then return json_build_object('error', a.error); end if;
  select * into c from erp.export_contract x where x.entity = p_entity;

  if p_limit is null or p_limit not between 1 and 5000 then v_error := 'bad_limit';
  elsif (c.scope = 'global' and p_company is not null) or (c.scope in ('empresa', 'empresa_ejercicio') and p_company is null)
     or (c.scope = 'empresa_ejercicio' and p_year is null)
     or (p_year is not null and not (c.scope = 'empresa_ejercicio' or (c.scope = 'empresa' and 'ejercicio' = any (c.columns))))
     or (p_modified_since is not null and c.mode <> 'incremental') then v_error := 'bad_params';
  end if;
  -- la vista y las columnas salen del contrato, nunca de la petición
  v_type := format('%I.%I', split_part(c.source_view, '.', 1), split_part(c.source_view, '.', 2));
  v_query := concat_ws('|', c.entity, c.version, coalesce(p_company::text, '-'), coalesce(p_year::text, '-'), coalesce(extract(epoch from p_modified_since)::text, '-'));
  if v_error is null and p_cursor is not null then
    v_after := erp.export_cursor_read(v_query, p_cursor);
    begin   -- todas las columnas del cursor, y con su tipo
      if v_after is null or exists (select 1 from unnest(c.key_columns) k where v_after->>k is null) then v_error := 'bad_cursor';
      else execute format('select 1 from jsonb_populate_record(null::%s, $1)', v_type) using v_after; end if;
    exception when others then v_error := 'bad_cursor';
    end;
  end if;
  if v_error is not null then
    perform erp.export_log_add(a.key_id, 'page', p_entity, p_company, v_error);
    return json_build_object('error', v_error);
  end if;

  select string_agg(format('t.%I', x), ', ' order by n) into v_cols from unnest(c.columns) with ordinality u(x, n);
  select string_agg(format('t.%I', x), ', ' order by n) into v_keys from unnest(c.key_columns) with ordinality u(x, n);
  v_from := case when c.source_function is null then v_type
                 else format('%I.%I($1, $2)', split_part(c.source_function, '.', 1), split_part(c.source_function, '.', 2)) end;
  if c.scope = 'empresas' then v_where := v_where || 't.empresa_id = any ($3)'::text; end if;
  if p_company is not null then v_where := v_where || 't.empresa_id = $1'::text; end if;
  if p_year is not null then v_where := v_where || 't.ejercicio = $2'::text; end if;
  if p_modified_since is not null then v_where := v_where || 't.registrado_en >= $4'::text; end if;
  if v_after is not null then
    v_where := v_where || format('(%s) > (select %s from jsonb_populate_record(null::%s, $5) t)', v_keys, v_keys, v_type);
  end if;
  -- una fila de más dice si hay otra página
  execute format('select array_agg(row_to_json(q)) from (select %s from %s t %s order by %s limit $6) q', v_cols, v_from,
                 case when cardinality(v_where) > 0 then 'where ' || array_to_string(v_where, ' and ') else '' end, v_keys)
    into v_rows using p_company, p_year, a.companies, p_modified_since, v_after, p_limit + 1;
  v_n := coalesce(cardinality(v_rows), 0);
  v_more := v_n > p_limit;
  if v_more then
    v_n := p_limit; v_rows := v_rows[1:p_limit];
    v_next := erp.export_cursor(v_query, (select jsonb_object_agg(k, v_rows[p_limit]->>k) from unnest(c.key_columns) k));
  end if;
  perform erp.export_log_add(a.key_id, 'page', p_entity, p_company, 'ok', v_n);
  return json_build_object('entity', c.entity, 'company_id', p_company, 'year', p_year, 'generated_at', erp.export_now(), 'count', v_n, 'next_cursor', v_next,
    'rows', coalesce(array_to_json(v_rows), '[]'::json));
end $function$
;
