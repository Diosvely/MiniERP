-- =====================================================================
-- erp.form_349_at · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0163_intra_eu_periods   →   la vigente es la de 0163_intra_eu_periods
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.form_349_at(p_company uuid, p_from date, p_to date)
 RETURNS TABLE(section text, partner_id uuid, partner_name text, vat_registration_no text, op_key text, amount numeric, corrected_period text, previously_declared numeric, rectified_before numeric)
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
#variable_conflict use_column
begin
  if erp.company_tax_type(p_company) = 'IGIC' then return; end if;   -- Canarias no está en el territorio del IVA de la UE
  return query
  with o as materialized (select * from erp.form_349_ops(p_company)),
  now_ as (select o.partner_id, o.op_key, sum(o.amount) as amount from o
           where o.op_date between p_from and p_to and (o.original_date is null or o.original_date >= p_from) group by 1, 2),
  yrs as (select distinct extract(year from o.original_date)::int as y from o where o.op_date between p_from and p_to and o.original_date < p_from),
  per as materialized (select yrs.y, p.* from yrs cross join lateral erp.form_349_periods(p_company, yrs.y) p),
  r as (select distinct o.partner_id, o.op_key, per.y, per.period, per.date_from, per.date_to
        from o join per on o.original_date between per.date_from and per.date_to
        where o.op_date between p_from and p_to and o.original_date < p_from)
  select 'operation', n.partner_id, b.name, b.vat_registration_no, n.op_key, n.amount, null::text, null::numeric, null::numeric
  from now_ n join erp.business_partners b on b.id = n.partner_id where n.amount <> 0
  union all
  select 'rectification', r.partner_id, b.name, b.vat_registration_no, r.op_key, d.declared + c.total, r.period || ' ' || r.y, d.declared,
         case when c.earlier <> 0 then d.declared + c.earlier end
  from r join erp.business_partners b on b.id = r.partner_id
  cross join lateral (select coalesce(sum(o.amount), 0) as declared from o
                      where o.partner_id = r.partner_id and o.op_key = r.op_key and o.op_date between r.date_from and r.date_to
                        and (o.original_date is null or o.original_date >= r.date_from)) d
  cross join lateral (select coalesce(sum(o.amount), 0) as total, coalesce(sum(o.amount) filter (where o.op_date < p_from), 0) as earlier from o
                      where o.partner_id = r.partner_id and o.op_key = r.op_key and o.original_date between r.date_from and r.date_to
                        and o.op_date > r.date_to and o.op_date <= p_to) c
  order by 1, 3, 5, 7;
end $function$
;
