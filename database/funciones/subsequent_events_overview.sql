-- =====================================================================
-- erp.subsequent_events_overview · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0137_errors_estimates_related   →   la vigente es la de 0137_errors_estimates_related
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.subsequent_events_overview(p_company uuid, p_year integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare v_fy erp.fiscal_years;
begin
  if p_company is null or not erp.can_read(p_company) then raise exception 'Not allowed to read this company'; end if;
  select * into v_fy from erp.fiscal_years where company_id = p_company and year = p_year;
  if not found then raise exception 'Fiscal year % does not exist', p_year; end if;
  return jsonb_build_object('year', p_year, 'ending_date', v_fy.ending_date, 'status', v_fy.status, 'limit', erp.formulation_limit(p_company, p_year),
    'formulated_on', (select f.formulated_on from erp.accounts_formulations f where f.company_id = p_company and f.year = p_year),
    'open', v_fy.status = 'open' and not exists (select 1 from erp.accounts_formulations f where f.company_id = p_company and f.year = p_year),
    'events', coalesce((select jsonb_agg(jsonb_build_object('id', e.id, 'date', e.event_date, 'description', e.description, 'kind', e.kind, 'effect', e.estimated_effect,
        'notes', e.notes, 'status', e.status, 'partner', (select b.name from erp.business_partners b where b.id = e.partner_id),
        'entries', (select coalesce(jsonb_agg(j.entry_no order by j.entry_no), '[]') from erp.journal_entries j where j.id = any (e.entry_ids))) order by e.event_date, e.created_at)
      from erp.subsequent_events e where e.company_id = p_company and e.year = p_year), '[]'),
    'customers', coalesce((select jsonb_agg(jsonb_build_object('partner_id', x.partner_id, 'name', x.name, 'balance', x.balance) order by x.balance desc)
      from (select i.partner_id, max(i.partner_name) as name, sum(i.pending) as balance from erp.open_items(p_company, v_fy.ending_date) i
            where i.invoice_type = 'sale' and i.pending > 0
              and not exists (select 1 from erp.receivable_impairments r where r.invoice_id = i.invoice_id and r.status = 'active')
            group by i.partner_id) x), '[]'));
end $function$
;
