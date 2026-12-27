-- =====================================================================
-- erp.export_tombstones_page · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0148_public_export_api   →   la vigente es la de 0148_public_export_api
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.export_tombstones_page(p_key text, p_since timestamp with time zone, p_cursor text DEFAULT NULL::text, p_limit integer DEFAULT 1000)
 RETURNS json
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare a record; v_error text; v_after bigint; v_query text; v_rows json; v_n int; v_last bigint; v_next text; k uuid[];
begin
  select * into a from erp.export_authorize(p_key, 'tombstones');
  if a.error is not null then return json_build_object('error', a.error); end if;
  -- los permisos de la clave, no las demo de hoy: una empresa que dejó de ser demo tiene que salir aquí
  select x.company_ids into k from erp.export_keys x where x.id = a.key_id;
  v_query := concat_ws('|', 'tombstones', extract(epoch from p_since)::text);
  if p_limit is null or p_limit not between 1 and 5000 then v_error := 'bad_limit';
  elsif p_since is null or p_since < now() - interval '400 days' then v_error := 'bad_params';
  elsif p_cursor is not null then
    begin v_after := (erp.export_cursor_read(v_query, p_cursor)->>'seq')::bigint; exception when others then v_after := null; end;
    if v_after is null then v_error := 'bad_cursor'; end if;
  end if;
  if v_error is not null then
    perform erp.export_log_add(a.key_id, 'tombstones', null, null, v_error);
    return json_build_object('error', v_error);
  end if;
  select json_agg(json_build_object('entity', q.entity, 'empresa_id', q.company_id, 'record_id', q.record_id, 'deleted_at', q.deleted_at) order by q.seq) filter (where q.n <= p_limit),
         count(*) filter (where q.n <= p_limit), max(q.seq) filter (where q.n <= p_limit), case when count(*) > p_limit then 'more' end
    into v_rows, v_n, v_last, v_next
  from (select t.*, row_number() over (order by t.seq) as n from erp.export_tombstones t
        where t.deleted_at >= p_since and t.seq > coalesce(v_after, 0) and (k is null or t.company_id = any (k)) and (t.entity = 'empresa' or t.entity = any (a.entities))
        order by t.seq limit p_limit + 1) q;
  if v_next is not null then v_next := erp.export_cursor(v_query, jsonb_build_object('seq', v_last)); end if;
  perform erp.export_log_add(a.key_id, 'tombstones', null, null, 'ok', v_n);
  return json_build_object('entity', 'tombstones', 'generated_at', erp.export_now(), 'count', v_n, 'next_cursor', v_next, 'rows', coalesce(v_rows, '[]'::json));
end $function$
;
