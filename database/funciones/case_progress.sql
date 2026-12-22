-- =====================================================================
-- erp.case_progress · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0067_case_screen 0137_errors_estimates_related   →   la vigente es la de 0137_errors_estimates_related
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.case_progress(p_company uuid)
 RETURNS TABLE(n integer, phase text, date_label text, date_label_en text, title text, title_en text, entry text, why text, why_en text, screen text, checklist_code text, status text, entries jsonb)
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare v_case erp.cases; v_cl jsonb;
begin
  if not erp.can_read(p_company) then raise exception 'Not allowed to read this company'; end if;
  select * into v_case from erp.cases where key = (select case_key from erp.companies where id = p_company);
  if not found then raise exception 'No case loaded in this company'; end if;
  select jsonb_object_agg(k.code, k.status) into v_cl from erp.closing_checklist(p_company, v_case.year) k;
  -- 0137 · v0.98.0: los pasos de Financiera IV no están en la lista del cierre
  v_cl := v_cl || jsonb_build_object(
    'sub_adjusts',    case when exists (select 1 from erp.subsequent_events x where x.company_id = p_company and x.status = 'active' and x.kind = 'adjusts') then 'done' else 'pending' end,
    'sub_disclosure', case when exists (select 1 from erp.subsequent_events x where x.company_id = p_company and x.status = 'active' and x.kind = 'disclosure') then 'done' else 'pending' end,
    'formulated',     case when exists (select 1 from erp.accounts_formulations x where x.company_id = p_company) then 'done' else 'pending' end,
    'estimate',       case when exists (select 1 from erp.asset_estimate_changes x where x.company_id = p_company) then 'done' else 'pending' end,
    'method_change',  case when exists (select 1 from erp.stock_method_changes x where x.company_id = p_company) then 'done' else 'pending' end,
    'related_op',     case when exists (select 1 from erp.related_party_operations x where x.company_id = p_company) then 'done' else 'pending' end,
    'prior_error',    case when exists (select 1 from erp.prior_period_adjustments x where x.company_id = p_company and x.status = 'active' and x.kind = 'error') then 'done' else 'pending' end);
  return query
  select s.n, s.phase, s.date_label, s.date_label_en, s.title, s.title_en, s.entry, s.why, s.why_en, s.screen, s.checklist_code,
         case when exists (select 1 from erp.case_entries ce where ce.company_id = p_company and ce.n = s.n) then 'done'
              when s.n = 14 and exists (select 1 from erp.case_entries ce where ce.company_id = p_company and ce.n = 13) then 'done'
              when s.checklist_code is not null and v_cl->>s.checklist_code in ('done', 'na') then 'done'
              else 'pending' end,
         coalesce((select jsonb_agg(jsonb_build_object('entry_id', j.id, 'year', fy.year, 'entry_no', j.entry_no, 'date', j.posting_date,
                                                       'description', j.description) order by j.posting_date, j.entry_no)
                   from erp.case_entries ce join erp.journal_entries j on j.id = ce.entry_id
                   join erp.fiscal_years fy on fy.id = j.fiscal_year_id
                   where ce.company_id = p_company and ce.n = s.n), '[]'::jsonb)
  from erp.case_steps s where s.case_key = v_case.key
  order by s.n;
end $function$
;
