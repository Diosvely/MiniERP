-- =====================================================================
-- erp.flash_case_salsas · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0138_daily_flash   →   la vigente es la de 0138_daily_flash
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.flash_case_salsas(p_company uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare r uuid; v uuid; i int; v_day date;
  days int[] := array[2, 3, 4, 5, 8, 9, 10, 11, 12];
  rb numeric[] := array[96, 95, 94, 92, 90, 98, 95, 96, 94]; vb numeric[] := array[53, 54, 52, 55, 53, 54, 52, 53, 54];   -- cajas: 850 y 480
  rh numeric[] := array[29, 29, 29, 29, 29, 30, 29, 29, 29]; vh numeric[] := array[16, 17, 16, 17, 16, 17, 16, 17, 16];   -- horas: 262 y 148
  rk numeric[] := array[79, 78, 78, 76, 74, 81, 78, 79, 77]; vk numeric[] := array[32, 33, 31, 33, 32, 33, 32, 32, 32];   -- kilos: 700 y 290
begin
  select id into r from erp.cost_products where company_id = p_company and code = 'R'; select id into v from erp.cost_products where company_id = p_company and code = 'V';
  if r is null or v is null or exists (select 1 from erp.operating_plan_lines where company_id = p_company and year = 2027 and month = 3) then return; end if;
  insert into erp.operating_plan_lines (company_id, year, month, kind, product_id, concept, concept_en, unit, qty, price, sort) values
    (p_company, 2027, 3, 'product',  r, 'Mojo rojo', 'Red mojo', 'box', 2000, 12, 1), (p_company, 2027, 3, 'product', v, 'Mojo verde', 'Green mojo', 'box', 1000, 10, 2),
    (p_company, 2027, 3, 'labour',   null, 'Mano de obra', 'Labour', 'h', 0.32, 12, 1),
    (p_company, 2027, 3, 'material', r, 'Pimienta', 'Pepper', 'kg', 0.8, 6, 1), (p_company, 2027, 3, 'material', v, 'Hierbas', 'Herbs', 'kg', 0.6, 5, 2),
    (p_company, 2027, 3, 'variable', null, 'Energía', 'Energy', 'eur', 1, 0.5, 1),
    (p_company, 2027, 3, 'fixed',    null, 'Publicidad', 'Advertising', 'eur', 1, 1000, 1);
  insert into erp.work_calendars (company_id, day, working, weight, note) values (p_company, '2027-03-01', false, 0, 'Parada de mantenimiento') on conflict do nothing;
  for i in 1..9 loop
    v_day := make_date(2027, 3, days[i]);
    insert into erp.production_reports (company_id, report_date, product_id, boxes, hours, hour_cost, sale_price, materials) values
      (p_company, v_day, r, rb[i], rh[i], 12.5, 12, jsonb_build_array(jsonb_build_object('concept', 'Pimienta', 'kg', rk[i], 'price', 6.3))),
      (p_company, v_day, v, vb[i], vh[i], 12.5, 10, jsonb_build_array(jsonb_build_object('concept', 'Hierbas', 'kg', vk[i], 'price', 5))) on conflict do nothing;
    insert into erp.daily_costs (company_id, cost_date, concept, amount) values (p_company, v_day, 'Energía', case when i = 9 then 76 else 78 end) on conflict do nothing;
  end loop;
  -- la publicidad: 900 ya gastados y 300 comprometidos para el día 20
  insert into erp.daily_costs (company_id, cost_date, concept, amount) select p_company, x::date, 'Publicidad', 300 from unnest(array['2027-03-02', '2027-03-05', '2027-03-10', '2027-03-20']) x on conflict do nothing;
end $function$
;
