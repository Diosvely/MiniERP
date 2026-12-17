-- =====================================================================
-- erp.stock_case_salsas_may · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0120_stock_kardex   →   la vigente es la de 0120_stock_kardex
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.stock_case_salsas_may(e uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare dist uuid; v1 jsonb; v2 jsonb;
begin
  if auth.uid() is not null and not erp.is_admin(e) then raise exception 'No permission: only the company admin can load a case'; end if;
  if exists (select 1 from erp.stock_settings where company_id = e) then return; end if;
  select id into dist from erp.business_partners where company_id = e and name = 'Distribuciones Ficticias Atlánticas SL';
  -- el almacén empieza en mayo, a precio medio ponderado (el método de la empresa)
  perform erp.save_stock_settings(jsonb_build_object('company_id', e, 'start_date', '2026-05-01', 'year', 2026, 'method', 'average'));
  perform erp.save_material(jsonb_build_object('company_id', e, 'code', 'ACEITE', 'name', 'Aceite', 'name_en', 'Oil', 'unit', 'kg',
    'stock_account', '310', 'purchase_account', '601', 'sort', 10));
  -- 30 y 31. Las compras de aceite de mayo (la factura con material crea la entrada del kárdex; IGIC 0 % en el aceite,
  -- AF-67) y los vales al centro 02 (molienda), en el orden del kárdex
  perform erp.case_invoice(e, 'purchase', dist, '2026-05-03', 'DA-5', 'Aceite de mayo (1)',
    '[{"account_no": "60100001", "amount": 3000, "tax_code": "IGIC0", "description": "Aceite · 600 kg a 5,00", "material": "ACEITE", "quantity": 600}]');
  v1 := erp.stock_post_move(jsonb_build_object('company_id', e, 'material', 'ACEITE', 'kind', 'issue', 'date', '2026-05-10', 'qty', 400,
    'center', '02', 'note', 'Vale 1 · molienda'));
  perform erp.case_invoice(e, 'purchase', dist, '2026-05-15', 'DA-6', 'Aceite de mayo (2)',
    '[{"account_no": "60100001", "amount": 2700, "tax_code": "IGIC0", "description": "Aceite · 500 kg a 5,40", "material": "ACEITE", "quantity": 500}]');
  perform erp.case_mark(e, 30);
  v2 := erp.stock_post_move(jsonb_build_object('company_id', e, 'material', 'ACEITE', 'kind', 'issue', 'date', '2026-05-20', 'qty', 450,
    'center', '02', 'note', 'Vale 2 · molienda'));
  perform erp.stock_post_move(jsonb_build_object('company_id', e, 'material', 'ACEITE', 'kind', 'return', 'date', '2026-05-25', 'qty', 10,
    'return_of', v2->>'id', 'note', 'Sobra de la molienda'));
  perform erp.case_mark(e, 31);
  -- 32. Recuento del 31 de mayo: en la estantería hay 255 kg
  perform erp.stock_count(jsonb_build_object('company_id', e, 'material', 'ACEITE', 'date', '2026-05-31', 'counted', 255,
    'note', 'Recuento de fin de mes'));
  perform erp.case_mark(e, 32);
  -- 33. Cierre de almacén de mayo (en «hasta el cierre», lo hace quien estudia)
  if (select case_mode from erp.companies where id = e) = 'full' then
    perform erp.stock_close_month(e, 2026, 5);
  end if;
end $function$
;
