-- =====================================================================
-- erp.hotel_front_case · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0143_hotel_bookings_daily_close   →   la vigente es la de 0143_hotel_bookings_daily_close
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.hotel_front_case(p_company uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare dir_p uuid; ota_p uuid; r record; v_till boolean := false; v_dept uuid; v_acc uuid; v_n int := 0;
begin
  if p_company is null or not erp.is_admin(p_company) then raise exception 'No permission: only the company admin can load a case'; end if;
  perform pg_advisory_xact_lock(hashtext('stays/' || p_company));
  if erp.hotel_front_state(p_company) is null then raise exception 'This step is only for the hotel case, once it is fully loaded'; end if;
  if erp.hotel_front_state(p_company) = 'done' then raise exception 'The cancellations and the close of 15 July are already in this company'; end if;
  perform erp.open_year_of(p_company, date '2026-07-15');
  select id into dir_p from erp.business_partners where company_id = p_company and name = 'Clientes directos (ficticios)';
  select id into ota_p from erp.business_partners where company_id = p_company and name = 'Clientes de la agencia online (ficticios)';
  -- el tercer trimestre ya está liquidado: los depósitos se cobran y se rectifican dentro de él, así que su IGIC no cambia
  perform set_config('erp.tax_settlement_engine', 'on', true);
  for r in select * from (values
      ('AN-2607-1', 'direct', dir_p, 'AD', date '2026-06-16', date '2026-07-20', date '2026-07-28', 1, 140, 336, date '2026-07-06'),
      ('AN-2607-2', 'direct', dir_p, 'AD', date '2026-06-17', date '2026-07-21', date '2026-07-29', 1, 140, 336, date '2026-07-08'),
      ('AN-2607-3', 'direct', dir_p, 'AD', date '2026-06-18', date '2026-07-23', date '2026-07-31', 1, 140, 336, date '2026-07-10'),
      ('AN-2607-4', 'direct', dir_p, 'AD', date '2026-06-18', date '2026-07-16', date '2026-07-24', 1, 140, 336, date '2026-07-13'),
      ('AN-2607-5', 'direct', dir_p, 'AD', date '2026-06-19', date '2026-07-22', date '2026-07-30', 1, 140, 336, date '2026-07-15'),
      ('AN-2607-6', 'online_agency', ota_p, 'SA', date '2026-06-16', date '2026-07-10', date '2026-07-14', 3, 130, 0, date '2026-07-07'),
      ('AN-2607-7', 'online_agency', ota_p, 'SA', date '2026-06-20', date '2026-07-24', date '2026-07-27', 6, 130, 0, date '2026-07-20'))
      t(code, segment, partner, bundle, booked, check_in, check_out, rooms, price, deposit, cancelled) order by t.cancelled loop
    perform erp.stay_cancel((erp.save_stay(jsonb_build_object('company_id', p_company, 'code', r.code, 'segment', r.segment, 'bundle', r.bundle, 'partner_id', r.partner, 'check_in', r.check_in, 'check_out', r.check_out,
      'rooms', r.rooms, 'price', r.price, 'booked_on', r.booked) || case when r.deposit > 0 then jsonb_build_object('deposit', r.deposit, 'deposit_date', '2026-07-01', 'bank_account_no', '57200001') else '{}'::jsonb end)->>'id')::uuid, r.cancelled);
    v_n := v_n + 1;
  end loop;
  perform set_config('erp.tax_settlement_engine', 'off', true);
  -- la caja del bar del 14 y del 15: solo en las empresas cargadas desde la v1.7.0, que ya venden 1.250,00 y 663,40 esos días
  if (select count(*) from erp.daily_sales d where d.company_id = p_company and (d.sale_date, d.total) in ((date '2026-07-14', 1250.00), (date '2026-07-15', 663.40))) = 2 then
    perform erp.save_daily_close(jsonb_build_object('company_id', p_company, 'date', '2026-07-14', 'card_fee_pct', 0.4));
    perform erp.save_daily_close(jsonb_build_object('company_id', p_company, 'date', '2026-07-15', 'card', 400, 'cash_counted', 213.40, 'bank_received', 1245));
    v_till := true;
    for r in select * from (values ('626', 'ADM', 'Servicios bancarios (comisiones de tarjeta)'), ('678', 'BAJ', 'Gastos excepcionales (descuadres de caja)')) q(prefix, dept, name) loop
      v_acc := erp.adjust_account(p_company, r.prefix, r.name);
      select id into v_dept from erp.departments where company_id = p_company and code = r.dept;
      insert into erp.account_departments (company_id, gl_account_id, department_id) select p_company, v_acc, v_dept where v_dept is not null on conflict do nothing;
    end loop;
  end if;
  return jsonb_build_object('cancelled', v_n, 'till', v_till);
end $function$
;
