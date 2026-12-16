-- =====================================================================
-- erp.save_material · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0120_stock_kardex   →   la vigente es la de 0120_stock_kardex
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.save_material(p jsonb)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
declare
  v_company uuid := (p->>'company_id')::uuid;
  v_code text := upper(btrim(p->>'code'));
  v_old erp.materials; v_id uuid;
begin
  if v_company is null or not erp.can_write(v_company) then raise exception 'No permission to write in this company'; end if;
  if v_code is null or v_code !~ '^[0-9A-Z]{1,10}$' then raise exception 'Material code: up to 10 letters or digits'; end if;
  select * into v_old from erp.materials where company_id = v_company and code = v_code;
  if found and (v_old.stock_account <> p->>'stock_account' or v_old.purchase_account <> p->>'purchase_account' or v_old.unit <> p->>'unit')
     and exists (select 1 from erp.stock_moves where material_id = v_old.id) then
    raise exception 'Material % already has moves: its unit and accounts cannot change', v_code;
  end if;
  insert into erp.materials (company_id, code, name, name_en, unit, stock_account, purchase_account, sort)
  values (v_company, v_code, btrim(p->>'name'), nullif(btrim(p->>'name_en'), ''), p->>'unit', p->>'stock_account',
          p->>'purchase_account', coalesce((p->>'sort')::int, 0))
  on conflict (company_id, code) do update set name = excluded.name, name_en = excluded.name_en, unit = excluded.unit,
    stock_account = excluded.stock_account, purchase_account = excluded.purchase_account, sort = excluded.sort
  returning id into v_id;
  return v_id;
end $function$
;
