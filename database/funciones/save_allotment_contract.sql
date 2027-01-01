-- =====================================================================
-- erp.save_allotment_contract · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0144_hotel_allotments_virtual_card 0159_advances_numbering   →   la vigente es la de 0159_advances_numbering
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.save_allotment_contract(p jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare
  v_company uuid := (p->>'company_id')::uuid; v_id uuid := nullif(p->>'id', '')::uuid; v_code text := nullif(btrim(p->>'code'), '');
  v_partner erp.business_partners; v_from date := nullif(btrim(p->>'start_date'), '')::date; v_to date := nullif(btrim(p->>'end_date'), '')::date;
  v_rooms int := nullif(btrim(p->>'rooms'), '')::int; v_days int := coalesce(nullif(btrim(p->>'release_days'), '')::int, 14); x record; v_bundle uuid; v_other text;
begin
  if v_company is null or not erp.can_write(v_company) then raise exception 'No permission to change the allotments of this company'; end if;
  if v_id is not null and not exists (select 1 from erp.allotment_contracts c where c.id = v_id and c.company_id = v_company) then raise exception 'Unknown allotment contract'; end if;
  select * into v_partner from erp.business_partners b where b.id = nullif(p->>'partner_id', '')::uuid and b.company_id = v_company;
  if v_partner.id is null or v_partner.partner_type <> 'customer' then raise exception 'Choose the customer of the allotment'; end if;
  if v_from is null or v_to is null or v_to < v_from then raise exception 'Write the first and the last night of the allotment'; end if;
  if v_to - v_from > 730 then raise exception 'An allotment lasts two years at most'; end if;
  if v_rooms is null or v_rooms <= 0 then raise exception 'Write how many rooms are kept every night'; end if;
  if v_days not between 0 and 365 then raise exception 'The release days go from 0 to 365'; end if;
  if jsonb_typeof(p->'lines') is distinct from 'array' or jsonb_array_length(p->'lines') = 0 then raise exception 'Write the net price of at least one board'; end if;
  perform pg_advisory_xact_lock(hashtext('allotments/' || v_company));
  -- las noches se cuentan por cliente: dos contratos suyos en las mismas fechas las contarían dos veces
  select c.code into v_other from erp.allotment_contracts c where c.company_id = v_company and c.partner_id = v_partner.id and c.id is distinct from v_id and c.start_date <= v_to and c.end_date >= v_from limit 1;
  if v_other is not null then raise exception 'That customer already has the allotment % on those dates', v_other; end if;
  if v_code is null then select 'C-' || erp.seq_no(count(*) + 1, 3) into v_code from erp.allotment_contracts c where c.company_id = v_company; end if;
  if exists (select 1 from erp.allotment_contracts c where c.company_id = v_company and c.code = v_code and c.id is distinct from v_id) then raise exception 'Allotment % already exists', v_code; end if;
  if v_id is null then
    insert into erp.allotment_contracts (company_id, partner_id, code, start_date, end_date, rooms, release_days, note)
    values (v_company, v_partner.id, v_code, v_from, v_to, v_rooms, v_days, nullif(btrim(p->>'note'), '')) returning id into v_id;
  else
    update erp.allotment_contracts set partner_id = v_partner.id, code = v_code, start_date = v_from, end_date = v_to, rooms = v_rooms, release_days = v_days, note = nullif(btrim(p->>'note'), '') where id = v_id;
    delete from erp.allotment_lines where contract_id = v_id;
  end if;
  for x in select btrim(l->>'bundle') as bundle, round(nullif(btrim(l->>'price'), '')::numeric, 2) as price from jsonb_array_elements(p->'lines') l loop
    select b.id into v_bundle from erp.bundles b where b.company_id = v_company and (b.code = upper(x.bundle) or b.id::text = x.bundle);
    if v_bundle is null then raise exception 'Choose the board of every price of the allotment'; end if;
    if x.price is null or x.price <= 0 then raise exception 'Write a net price over zero for every board'; end if;
    if exists (select 1 from erp.allotment_lines l where l.contract_id = v_id and l.bundle_id = v_bundle) then raise exception 'Each board goes only once in the allotment'; end if;
    insert into erp.allotment_lines (contract_id, company_id, bundle_id, price) values (v_id, v_company, v_bundle, x.price);
  end loop;
  return jsonb_build_object('id', v_id, 'code', v_code, 'nights', v_rooms * (v_to - v_from + 1));
end $function$
;
