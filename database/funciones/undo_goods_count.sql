-- =====================================================================
-- erp.undo_goods_count · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0131_retail_case   →   la vigente es la de 0131_retail_case
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.undo_goods_count(p_company uuid, p_year integer, p_month integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare v_last erp.goods_counts; v_no int;
begin
  if p_company is null or not erp.can_write(p_company) then raise exception 'No permission to register counts in this company'; end if;
  perform pg_advisory_xact_lock(hashtext('goods_count/' || p_company));
  v_last := erp.goods_last_count(p_company);
  if v_last.id is null or (v_last.year, v_last.month) <> (p_year, p_month) then
    raise exception 'Only the last count can be undone';
  end if;
  if v_last.entry_id is not null then
    v_no := erp.adjust_reverse(v_last.entry_id, v_last.count_date, 'Recuento deshecho');
  end if;
  update erp.goods_counts set status = 'undone',
    undo_entry_id = (select reversed_by from erp.journal_entries where id = v_last.entry_id) where id = v_last.id;
  return jsonb_build_object('count_id', v_last.id, 'entry_no', v_no);
end $function$
;
