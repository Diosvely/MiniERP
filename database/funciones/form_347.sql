-- =====================================================================
-- erp.form_347 · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0052_forms_347_349 0132_hotel_case 0133_online_store_case 0164_withholdings_when_due   →   la vigente es la de 0164_withholdings_when_due
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.form_347(p_company uuid, p_year integer)
 RETURNS TABLE(partner_id uuid, partner_name text, vat_registration_no text, op_key text, q1 numeric, q2 numeric, q3 numeric, q4 numeric, total numeric, missing_vat_no boolean, reverse_charge numeric, documents integer, cards integer)
 LANGUAGE sql
 STABLE
 SET search_path TO 'erp', 'public'
AS $function$
  with x as (
    select coalesce(erp.tax_id_key(bp.vat_registration_no), i.partner_id::text) as who, i.partner_id, i.id, case i.invoice_type when 'purchase' then 'A' else 'B' end as op_key,
           extract(quarter from i.posting_date)::int as q, c.rate_category in ('reverse_charge', 'reverse_charge_sale') as isp,
           -- importe total de la operación: base + impuesto repercutido + recargo (en la ISP el proveedor no repercute)
           (t.tax_base + case when c.rate_category = 'reverse_charge' then 0 else t.tax_amount end + t.surcharge_amount)
             * case when z.crossing then erp.service_share(i.id, t.tax_code) else 1 end as amount
    from erp.invoices i
    join erp.companies co on co.id = i.company_id
    join erp.invoice_tax_lines t on t.invoice_id = i.id
    join erp.tax_codes c on c.code = t.tax_code
    join erp.business_partners bp on bp.id = i.partner_id
    -- entre territorios y sin impuesto de aquí en la factura: la mercancía queda fuera (art. 33.2, letras g y h) y los servicios, dentro
    cross join lateral (select bp.tax_territory <> co.tax_territory and c.rate_category in ('export', 'not_subject', 'reverse_charge', 'reverse_charge_sale') as crossing) z
    where i.company_id = p_company and i.posting_date between make_date(p_year, 1, 1) and make_date(p_year, 12, 31)
      and i.withholding_amount = 0                                   -- con retención: van en el 190 o en el 180 (art. 33.2.i)
      and i.document_kind <> 'daily_summary'                         -- 0132 · AF-134: los resúmenes de tiques no son operaciones con un tercero identificado
      and not exists (select 1 from erp.sales_returns sr where sr.invoice_id = i.id)   -- 0133: ni las devoluciones de esos resúmenes
      and c.rate_category not in ('intra_eu', 'intra_eu_acquisition')
      and (c.rate_category <> 'export' or z.crossing)
      and not (z.crossing and co.tax_territory <> 'canary_islands' and bp.tax_territory = 'eu')   -- van en el 349
  )
  select (array_agg(bp.id order by bp.created_at, bp.id))[1], min(bp.name), min(bp.vat_registration_no), x.op_key,
         coalesce(round(sum(x.amount) filter (where x.q = 1), 2), 0), coalesce(round(sum(x.amount) filter (where x.q = 2), 2), 0),
         coalesce(round(sum(x.amount) filter (where x.q = 3), 2), 0), coalesce(round(sum(x.amount) filter (where x.q = 4), 2), 0),
         round(sum(x.amount), 2), erp.tax_id_key(min(bp.vat_registration_no)) is null,
         round(coalesce(sum(x.amount) filter (where x.isp), 0), 2), count(distinct x.id)::int, count(distinct x.partner_id)::int
  from x join erp.business_partners bp on bp.id = x.partner_id
  group by x.who, x.op_key
  having abs(round(sum(x.amount), 2)) > 3005.06                      -- «superior a 3.005,06 €», por cada persona (art. 33.1)
  order by x.op_key desc, min(bp.name);
$function$
;
