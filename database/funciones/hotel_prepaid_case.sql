-- =====================================================================
-- erp.hotel_prepaid_case · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0144_hotel_allotments_virtual_card 0161_tax_year_end   →   la vigente es la de 0161_tax_year_end
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.hotel_prepaid_case(p_company uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare v_agency uuid; v_acc uuid; v_dept uuid; r record; v_set jsonb := '[]'; x jsonb; v_stay uuid; v_old numeric; v_new numeric;
begin
  if p_company is null or not erp.is_admin(p_company) then raise exception 'No permission: only the company admin can load a case'; end if;
  perform pg_advisory_xact_lock(hashtext('case_load/' || p_company));
  if erp.hotel_prepaid_state(p_company) is null then raise exception 'This step is only for the hotel case, once it is fully loaded'; end if;
  if erp.hotel_prepaid_state(p_company) = 'done' then raise exception 'The prepaid stay is already in this company'; end if;
  perform erp.open_month_of(p_company, date '2026-07-28');
  -- el IGIC de julio ya está liquidado: se deshacen el tercer trimestre y los siguientes, y al acabar se vuelven a liquidar
  for r in select s.id, s.year, s.quarter, s.final_result, s.register_difference, s.difference_output, s.difference_input, s.outcome from erp.tax_settlements s
           where s.company_id = p_company and s.tax_type = 'IGIC' and s.status = 'posted' and (s.year, s.quarter) >= (2026, 3) order by s.year desc, s.quarter desc loop
    if r.year = 2026 and r.quarter = 3 then v_old := r.final_result; end if;
    v_set := jsonb_build_array(jsonb_build_object('y', r.year, 'q', r.quarter, 'refund', r.outcome = 'refund', 'accept', r.register_difference <> 0 or coalesce(r.difference_output, 1) <> 0 or coalesce(r.difference_input, 1) <> 0)) || v_set;
    perform erp.cancel_tax_settlement(r.id);
  end loop;
  select b.id into v_agency from erp.business_partners b where b.company_id = p_company and b.partner_type = 'customer' and b.vat_registration_no = 'B38221016';
  if v_agency is null then select q.partner_id into v_agency from erp.create_partner(p_company, 'customer', 'Agencia Online Ficticia de Reservas SL', 'B38221016', 'mainland') q; end if;
  v_stay := (erp.save_stay(jsonb_build_object('company_id', p_company, 'code', 'VIR-2607-1', 'segment', 'online_agency', 'bundle', 'SA', 'partner_id', v_agency, 'check_in', '2026-07-18', 'check_out', '2026-07-28',
    'rooms', 1, 'price', 130, 'booked_on', '2026-06-22', 'collect_model', 'virtual_card', 'commission_pct', 18, 'note', 'La agencia cobró al cliente y paga con tarjeta virtual'))->>'id')::uuid;
  x := erp.charge_virtual_card(v_stay, date '2026-07-28', 1.5, '57200001');
  v_acc := erp.adjust_account(p_company, '626', 'Servicios bancarios (comisiones de tarjeta)');
  select d.id into v_dept from erp.departments d where d.company_id = p_company and d.code = 'ADM';
  insert into erp.account_departments (company_id, gl_account_id, department_id) select p_company, v_acc, v_dept where v_dept is not null on conflict do nothing;
  for r in select (q->>'y')::int as y, (q->>'q')::int as q, (q->>'refund')::boolean as refund, (q->>'accept')::boolean as accept from jsonb_array_elements(v_set) q loop
    select p.final_result into v_new from erp.post_tax_settlement(p_company, 'IGIC', r.y, r.q, r.refund, r.accept) p;
    -- lo que el modelo del tercer trimestre pide de más se paga el mismo 20 de octubre
    if r.y = 2026 and r.q = 3 and v_new > v_old then
      perform erp.case_entry(p_company, date '2026-10-20', 'Pago del modelo 420 · 3T: IGIC de la estancia en prepago', jsonb_build_array(jsonb_build_array('4750', v_new - v_old, 0), jsonb_build_array('57200001', 0, v_new - v_old)));
    end if;
  end loop;
  return x;
end $function$
;
