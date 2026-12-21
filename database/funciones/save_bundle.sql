-- =====================================================================
-- erp.save_bundle · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0132_hotel_case   →   la vigente es la de 0132_hotel_case
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.save_bundle(p jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare
  v_company uuid := (p->>'company_id')::uuid;
  v_code text := upper(btrim(p->>'code'));
  v_name text := btrim(p->>'name');
  v_id uuid; x record; v_sum numeric := 0; v_n int := 0;
begin
  if v_company is null or not erp.can_write(v_company) then raise exception 'No permission to write in this company'; end if;
  if v_code is null or v_code !~ '^[0-9A-Z]{1,8}$' then raise exception 'Bundle code: up to 8 letters or digits'; end if;
  if nullif(v_name, '') is null then raise exception 'Name the bundle'; end if;
  if jsonb_typeof(p->'parts') <> 'array' or jsonb_array_length(p->'parts') = 0 then raise exception 'Write at least one part of the bundle'; end if;
  for x in select l from jsonb_array_elements(p->'parts') l loop
    if nullif(btrim(x.l->>'name'), '') is null then raise exception 'Name every part of the bundle'; end if;
    if nullif(btrim(x.l->>'price'), '') is null or (x.l->>'price')::numeric < 0 then
      raise exception 'Write the standalone price of every part (zero or more)';
    end if;
    if nullif(btrim(x.l->>'account_no'), '') is null or btrim(x.l->>'account_no') !~ '^7' then
      raise exception 'Every part needs its revenue account (group 7)';
    end if;
    v_sum := v_sum + (x.l->>'price')::numeric;
  end loop;
  if v_sum <= 0 then raise exception 'The standalone prices of the bundle add up to zero: write the price of each part'; end if;
  insert into erp.bundles (company_id, code, name, name_en) values (v_company, v_code, v_name, nullif(btrim(p->>'name_en'), ''))
  on conflict (company_id, code) do update set name = excluded.name, name_en = excluded.name_en
  returning id into v_id;
  delete from erp.bundle_parts where bundle_id = v_id;
  for x in select l, o from jsonb_array_elements(p->'parts') with ordinality t(l, o) loop
    v_n := v_n + 1;
    insert into erp.bundle_parts (bundle_id, company_id, sort, name, name_en, account_id, standalone_price)
    values (v_id, v_company, v_n, btrim(x.l->>'name'), nullif(btrim(x.l->>'name_en'), ''),
            erp.retail_account(v_company, btrim(x.l->>'account_no'), left(btrim(x.l->>'account_no'), 3), btrim(x.l->>'name')),
            round((x.l->>'price')::numeric, 2));
  end loop;
  return jsonb_build_object('id', v_id, 'code', v_code, 'parts', v_n);
end $function$
;
