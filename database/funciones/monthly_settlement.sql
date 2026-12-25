-- =====================================================================
-- erp.monthly_settlement · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0144_hotel_allotments_virtual_card   →   la vigente es la de 0144_hotel_allotments_virtual_card
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.monthly_settlement(p_company uuid, p_partner uuid, p_month date)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare f date := date_trunc('month', p_month)::date; t date; x jsonb; r record; v_ids uuid[]; v_inv uuid[] := '{}';
begin
  if p_company is null or not erp.can_write(p_company) then raise exception 'No permission to write in this company'; end if;
  perform pg_advisory_xact_lock(hashtext('recurring/' || p_company));
  x := erp.monthly_settlement_preview(p_company, p_partner, p_month);
  if (x->>'nothing')::boolean then raise exception 'There is nothing left to invoice to % in %', x->>'partner', to_char(f, 'MM/YYYY'); end if;
  t := (x->>'date')::date;
  perform erp.open_month_of(p_company, t);
  -- una factura por tipo de impuesto: lo normal es una sola
  for r in select s.tax_code, array_agg(s.id order by s.code) as ids from erp.stays s
           where s.company_id = p_company and s.partner_id = p_partner and s.status in ('reserved', 'in_house') and s.collect_model = 'hotel' and s.check_out - 1 between f and t group by s.tax_code order by 1 loop
    v_inv := v_inv || (erp.stay_checkout(jsonb_build_object('stay_ids', to_jsonb(r.ids), 'date', t, 'collect', false))->>'invoice_id')::uuid;
  end loop;
  for r in select d.recurring_id, d.invoice_date from erp.recurring_due(p_company, extract(year from f)::int, extract(month from f)::int) d join erp.recurring_invoices q on q.id = d.recurring_id
           where q.partner_id = p_partner and d.invoice_id is null order by d.invoice_date, d.recurring_id loop
    v_inv := v_inv || erp.recurring_issue(p_company, r.recurring_id, r.invoice_date);
  end loop;
  return (select jsonb_build_object('partner', x->>'partner', 'month', f, 'nights', x->'stays'->'nights', 'invoices', jsonb_agg(jsonb_build_object('id', i.id, 'invoice_no', i.invoice_no, 'date', i.invoice_date, 'due_date', i.due_date,
            'base', i.total_base, 'tax', i.total_tax, 'total', i.total_amount) order by i.invoice_no), 'base', sum(i.total_base), 'tax', sum(i.total_tax), 'total', sum(i.total_amount)) from erp.invoices i where i.id = any (v_inv));
end $function$
;
