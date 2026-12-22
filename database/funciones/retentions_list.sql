-- =====================================================================
-- erp.retentions_list · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0134_construction_case   →   la vigente es la de 0134_construction_case
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.retentions_list(p_company uuid, p_date date)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
begin
  if not erp.can_read(p_company) then return null; end if;
  return (
    with t as (
      select r.side, r.partner_id, r.contract_id, bp.name as partner, c.code, c.name as contract, c.name_en as contract_en, min(r.due_date) as due_date,
             sum(r.amount) as retained, sum(r.released) as released, sum(r.amount - r.released) as pending,
             sum(r.amount - r.released) filter (where r.due_date > (p_date + interval '1 year')::date) as long_term,
             sum(r.amount - r.released) filter (where r.due_date <= p_date) as due_now,
             sum(r.amount - r.released) filter (where r.is_long and r.due_date <= (p_date + interval '1 year')::date) as to_reclass
      from erp.retentions r join erp.business_partners bp on bp.id = r.partner_id left join erp.contracts c on c.id = r.contract_id
      where r.company_id = p_company and r.posting_date <= p_date group by r.side, r.partner_id, r.contract_id, bp.name, c.code, c.name, c.name_en)
    select jsonb_build_object('date', p_date,
      'rows', coalesce(jsonb_agg(jsonb_build_object('side', t.side, 'partner_id', t.partner_id, 'partner', t.partner, 'contract_id', t.contract_id, 'code', t.code,
        'contract', t.contract, 'contract_en', t.contract_en, 'due_date', t.due_date, 'retained', t.retained, 'released', t.released, 'pending', t.pending,
        'long_term', coalesce(t.long_term, 0), 'due_now', coalesce(t.due_now, 0)) order by t.side desc, t.code, t.partner), '[]'::jsonb),
      'receivable', coalesce(sum(t.pending) filter (where t.side = 'sale'), 0), 'payable', coalesce(sum(t.pending) filter (where t.side = 'purchase'), 0),
      'to_reclass', coalesce(sum(t.to_reclass), 0),
      'moves', coalesce((select jsonb_agg(jsonb_build_object('date', m.move_date, 'kind', m.kind, 'side', m.side, 'partner', bp.name, 'amount', m.amount,
          'entry_no', j.entry_no) order by m.move_date, j.entry_no) from erp.retention_moves m join erp.journal_entries j on j.id = m.entry_id
          left join erp.business_partners bp on bp.id = m.partner_id where m.company_id = p_company), '[]'::jsonb)) from t);
end $function$
;
