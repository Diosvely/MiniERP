-- =====================================================================
-- erp.hotel_ric_case · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0145_ric_replacement_reserve   →   la vigente es la de 0145_ric_replacement_reserve
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.hotel_ric_case(p_company uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare v_state text; l jsonb; x jsonb; v_amount numeric; v_id uuid; v_a numeric; v_b numeric; v_dept uuid;
begin
  if p_company is null or not erp.is_admin(p_company) then raise exception 'No permission: only the company admin can load a case'; end if;
  perform pg_advisory_xact_lock(hashtext('case_load/' || p_company));
  v_state := erp.hotel_ric_state(p_company);
  if v_state is null then raise exception 'This step is only for the hotel case, once it is fully loaded'; end if;
  if v_state = 'done' then raise exception 'The RIC of 2026 is already in this company'; end if;
  if v_state = 'closed' then raise exception 'The corporate tax of 2026 is already posted in this company: undo it to add the RIC'; end if;
  if v_state = 'settle' then raise exception 'Settle the four quarters of 2026 before adding the RIC'; end if;
  l := erp.ric_limit(p_company, 2026, 100000);
  v_amount := round((l->>'limit')::numeric * 0.50, 2);
  x := erp.ric_allocate(jsonb_build_object('company_id', p_company, 'year', 2026, 'amount', v_amount, 'dividend', 100000)); v_id := (x->>'id')::uuid;
  -- el impuesto, en la cuenta por departamentos: por debajo del GOP
  select d.id into v_dept from erp.departments d where d.company_id = p_company and d.code = 'BAJ';
  insert into erp.account_departments (company_id, gl_account_id, department_id) select p_company, g.id, v_dept from erp.gl_accounts g where g.company_id = p_company and g.account_no like '6300%' and g.account_type = 'posting' and v_dept is not null on conflict do nothing;
  perform erp.close_fiscal_year(p_company, 2026, true);
  perform erp.ric_distribute(v_id, date '2027-06-30');
  -- el plan, a escala: 180, 70 y 50 de cada 300
  v_a := round(v_amount * 180 / 300, 2); v_b := round(v_amount * 70 / 300, 2);
  insert into erp.ric_investments (company_id, allocation_id, description, kind, amount, planned_date) values
    (p_company, v_id, 'Renovar 40 habitaciones (elementos nuevos)', 'A', v_a, date '2027-11-30'),
    (p_company, v_id, 'Equipo nuevo de cocina', 'A', v_b, date '2028-05-31'),
    (p_company, v_id, 'Placas solares', 'C', v_amount - v_a - v_b, date '2028-10-31');
  return x;
end $function$
;
