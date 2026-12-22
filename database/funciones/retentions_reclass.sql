-- =====================================================================
-- erp.retentions_reclass · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0134_construction_case   →   la vigente es la de 0134_construction_case
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.retentions_reclass(p_company uuid, p_date date)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare r record; v_fy erp.fiscal_years; v_entry uuid; v_no int; v_s int; v_n int := 0; v_total numeric := 0;
begin
  if p_company is null or not erp.can_write(p_company) then raise exception 'No permission to write in this company'; end if;
  if p_date is null then raise exception 'Write the date'; end if;
  v_fy := erp.open_year_of(p_company, p_date);
  perform pg_advisory_xact_lock(hashtext('retentions/' || p_company));
  for r in select t.partner_id, t.side, sum(t.amount - t.released) as amount from erp.retentions t
           where t.company_id = p_company and t.is_long and t.posting_date <= p_date and t.due_date <= (p_date + interval '1 year')::date
           group by t.partner_id, t.side having sum(t.amount - t.released) > 0 order by t.side, t.partner_id loop
    if v_entry is null then
      insert into erp.journal_entries (company_id, fiscal_year_id, posting_date, description)
      values (p_company, v_fy.id, p_date, 'Retenciones de garantía que vencen en doce meses: de largo a corto plazo') returning id into v_entry;
    end if;
    v_s := case r.side when 'sale' then 1 else -1 end;
    insert into erp.journal_lines (entry_id, company_id, line_no, gl_account_id, debit, credit, partner_id) values
      (v_entry, p_company, v_n + 1, erp.retention_account(r.partner_id, false), greatest(v_s * r.amount, 0), greatest(-v_s * r.amount, 0), r.partner_id),
      (v_entry, p_company, v_n + 2, erp.retention_account(r.partner_id, true), greatest(-v_s * r.amount, 0), greatest(v_s * r.amount, 0), r.partner_id);
    v_n := v_n + 2; v_total := v_total + r.amount;
    update erp.retentions t set is_long = false where t.company_id = p_company and t.partner_id = r.partner_id and t.side = r.side and t.is_long
      and t.posting_date <= p_date and t.due_date <= (p_date + interval '1 year')::date;
  end loop;
  if v_entry is null then return jsonb_build_object('amount', 0, 'entry_no', null); end if;
  v_no := erp.post_entry(v_entry);
  insert into erp.retention_moves (company_id, kind, move_date, amount, entry_id) values (p_company, 'reclass', p_date, v_total, v_entry);
  return jsonb_build_object('amount', v_total, 'entry_no', v_no);
end $function$
;
