-- =====================================================================
-- erp.case_continue · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0131_retail_case 0132_hotel_case 0133_online_store_case 0134_construction_case 0135_advisory_case 0136_budget_engines 0137_errors_estimates_related 0141_shorter_case_loads   →   la vigente es la de 0141_shorter_case_loads
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.case_continue(p_company uuid, p_months integer DEFAULT 1)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare l erp.case_loads; i int := 0; v_mk int; v_fy uuid;
begin
  if p_company is null or not erp.is_admin(p_company) then raise exception 'No permission: only the company admin can load a case'; end if;
  perform pg_advisory_xact_lock(hashtext('case_load/' || p_company));
  select * into l from erp.case_loads where company_id = p_company;
  if not found then raise exception 'This company has no case being loaded'; end if;
  -- v1.0.2 · con p_months = 0, la tanda más corta: un mes; en la asesoría, medio (primero las 80 igualas y, en otra llamada, el resto)
  if p_months = 0 and l.case_key = 'mareta_alta' and l.next_month <= l.last_month
     and not exists (select 1 from erp.recurring_runs x where x.company_id = p_company and x.year = 2026 and x.month = l.next_month) then
    select id into v_fy from erp.fiscal_years where company_id = p_company and year = 2026;
    select coalesce(max(entry_no), 0) into v_mk from erp.journal_entries where fiscal_year_id = v_fy;
    perform erp.run_recurring(p_company, 2026, l.next_month);
    perform erp.retail_case_mark(p_company, 2, v_mk);
    return jsonb_build_object('company_id', p_company, 'case', l.case_key, 'next_month', l.next_month, 'last_month', l.last_month,
      'left', l.last_month - l.next_month + 1, 'done', false,
      'entries', (select count(*) from erp.journal_entries j where j.company_id = p_company and j.status = 'posted'));
  end if;
  while l.next_month <= l.last_month and i < greatest(coalesce(p_months, 1), 1) loop
    if l.case_key = 'tajinaste_rojo' then perform erp.retail_case_month(p_company, l.next_month, l.mode);
    elsif l.case_key = 'cardon_azul' then perform erp.hotel_case_month(p_company, l.next_month, l.mode);   -- v0.93.0
    elsif l.case_key = 'malpais_cosmetica' then perform erp.online_case_month(p_company, l.next_month, l.mode);   -- v0.94.0
    elsif l.case_key = 'jable_oscuro' then perform erp.construction_case_month(p_company, l.next_month, l.mode);   -- v0.95.0
    elsif l.case_key = 'mareta_alta' then perform erp.advisory_case_month(p_company, l.next_month, l.mode);   -- v0.96.0
    elsif l.case_key = 'salsas_laurisilva' then perform erp.fin4_case_stage(p_company, l.next_month, l.mode);   -- v0.98.0: por tandas
    else raise exception 'Case % does not load by months', l.case_key; end if;
    l.next_month := l.next_month + 1; i := i + 1;
  end loop;
  if l.next_month > l.last_month and i > 0 then perform erp.budget_case_model(p_company); end if;   -- v0.97.0 · con el año entero, su presupuesto del siguiente
  update erp.case_loads set next_month = l.next_month, updated_at = now() where company_id = p_company;
  return jsonb_build_object('company_id', p_company, 'case', l.case_key, 'next_month', l.next_month, 'last_month', l.last_month,
    'left', greatest(l.last_month - l.next_month + 1, 0), 'done', l.next_month > l.last_month,
    'entries', (select count(*) from erp.journal_entries j where j.company_id = p_company and j.status = 'posted'));
end $function$
;
