-- =====================================================================
-- erp.save_stay · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0132_hotel_case 0133_online_store_case 0143_hotel_bookings_daily_close 0144_hotel_allotments_virtual_card 0159_advances_numbering   →   la vigente es la de 0159_advances_numbering
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.save_stay(p jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare
  v_company uuid := (p->>'company_id')::uuid;
  v_in date := nullif(btrim(p->>'check_in'), '')::date;
  v_out date := nullif(btrim(p->>'check_out'), '')::date;
  v_rooms int := coalesce(nullif(btrim(p->>'rooms'), '')::int, 1);
  v_price numeric := round(nullif(btrim(p->>'price'), '')::numeric, 2);
  v_dep numeric := round(coalesce(nullif(btrim(p->>'deposit'), '')::numeric, 0), 2);
  v_dep_date date := nullif(btrim(p->>'deposit_date'), '')::date;
  v_seg text := coalesce(nullif(btrim(p->>'segment'), ''), 'direct');
  v_code text := nullif(btrim(p->>'code'), '');
  v_booked date := nullif(btrim(p->>'booked_on'), '')::date;   -- v1.7.0: el día en que se hizo la reserva
  v_model text := coalesce(nullif(btrim(p->>'collect_model'), ''), 'hotel');   -- v1.8.0: 'virtual_card' = la agencia cobra y paga el neto
  v_comm numeric := round(nullif(btrim(p->>'commission_pct'), '')::numeric, 2); v_public numeric;
  v_tax text := upper(nullif(btrim(p->>'tax_code'), ''));
  v_bundle erp.bundles; v_partner erp.business_partners; v_fy erp.fiscal_years; v_tt text;
  v_entry uuid; v_id uuid; v_no int; v_dep_inv uuid; v_dep_total numeric := v_dep; v_dep_acc uuid;
begin
  if v_company is null or not erp.can_write(v_company) then raise exception 'No permission to register stays in this company'; end if;
  if v_in is null or v_out is null then raise exception 'Write the check-in and check-out dates'; end if;
  if v_out <= v_in then raise exception 'Check-out must be after check-in (at least one night)'; end if;
  if v_rooms <= 0 then raise exception 'The stay needs at least one room'; end if;
  if v_price is null or v_price <= 0 then raise exception 'Write the price per room and night (without tax)'; end if;
  if v_model not in ('hotel', 'virtual_card') then raise exception 'Invalid collection model: %', v_model; end if;
  if v_model = 'virtual_card' then
    if v_comm is null or v_comm < 0 or v_comm >= 100 then raise exception 'Write the commission of the agency (from 0 to less than 100 %%)'; end if;
    if v_dep > 0 then raise exception 'With a virtual card there is no deposit: the agency pays at check-out'; end if;
    v_public := v_price; v_price := round(v_price * (1 - v_comm / 100), 2);   -- la estancia guarda el neto: es lo que gana el hotel
  end if;
  if v_seg not in ('tour_operator', 'direct', 'online_agency', 'other') then raise exception 'Invalid segment: %', v_seg; end if;
  select * into v_bundle from erp.bundles where company_id = v_company
    and (code = upper(btrim(p->>'bundle')) or id::text = btrim(p->>'bundle'));
  if v_bundle.id is null then raise exception 'Choose the board of the stay (a bundle)'; end if;
  select * into v_partner from erp.business_partners where id = nullif(p->>'partner_id', '')::uuid and company_id = v_company;
  if v_partner.id is null or v_partner.partner_type not in ('customer', 'both') then raise exception 'Choose the customer of the stay'; end if;
  select case when tax_territory = 'canary_islands' then 'IGIC' else 'VAT' end into v_tt from erp.companies where id = v_company;
  v_tax := coalesce(v_tax, case v_tt when 'IGIC' then 'IGIC7' else 'IVA10' end);
  if not exists (select 1 from erp.tax_codes t where t.code = v_tax and t.tax_type = v_tt) then raise exception 'Choose a % rate', v_tt; end if;
  if v_dep < 0 then raise exception 'The deposit cannot be negative'; end if;
  if v_dep >= v_rooms * (v_out - v_in) * v_price then raise exception 'The deposit must be less than the stay'; end if;
  if v_dep_date is not null and v_dep_date > v_in then raise exception 'The deposit is collected before check-in'; end if;
  v_booked := coalesce(v_booked, least(v_dep_date, current_date, v_in));
  if v_booked > v_in then raise exception 'The booking date cannot be after check-in'; end if;
  if v_booked > v_dep_date then raise exception 'The booking date cannot be after the deposit'; end if;
  perform pg_advisory_xact_lock(hashtext('stays/' || v_company));
  if v_code is null then
    select 'E-' || erp.seq_no(count(*) + 1, 4) into v_code from erp.stays where company_id = v_company;
  end if;
  if exists (select 1 from erp.stays where company_id = v_company and code = v_code) then raise exception 'Stay % already exists', v_code; end if;
  if v_dep > 0 and v_dep_date is not null then
    -- 0133 · AF-138: el cobro anticipado devenga el IGIC (como en el ADR 0069): factura de anticipo, 438 + 477, y su cobro
    v_fy := erp.open_year_of(v_company, v_dep_date);
    v_dep_acc := erp.adjust_account(v_company, '438', 'Anticipos de clientes');
    select x.invoice_id, x.entry_no into v_dep_inv, v_no from erp.post_invoice(jsonb_build_object('company_id', v_company, 'invoice_type', 'sale',
      'document_kind', 'invoice', 'is_advance', true, 'partner_id', v_partner.id, 'invoice_date', v_dep_date,
      'description', 'Depósito de la reserva ' || v_code || ' · ' || v_partner.name,
      'lines', jsonb_build_array(jsonb_build_object('account_no',
        (select g.account_no from erp.gl_accounts g where g.id = v_dep_acc),
        'amount', v_dep, 'tax_code', v_tax, 'description', 'Depósito de la reserva (anticipo)')))) x;
    select iv.entry_id, iv.total_amount into v_entry, v_dep_total from erp.invoices iv where iv.id = v_dep_inv;
    perform erp.post_payment(jsonb_build_object('company_id', v_company, 'payment_type', 'collection', 'partner_id', v_partner.id,
      'payment_date', v_dep_date, 'cash_account_no', erp.bank_account_of(v_company, p->>'bank_account_no'),
      'applications', jsonb_build_array(jsonb_build_object('invoice_id', v_dep_inv, 'amount', v_dep_total))));
  end if;
  insert into erp.stays (company_id, code, segment, bundle_id, partner_id, check_in, check_out, rooms, price, tax_code, deposit,
                         deposit_date, deposit_entry_id, deposit_invoice_id, note, booked_on, collect_model, public_price, commission_pct)
  values (v_company, v_code, v_seg, v_bundle.id, v_partner.id, v_in, v_out, v_rooms, v_price, v_tax, v_dep, v_dep_date, v_entry, v_dep_inv,
          nullif(btrim(p->>'note'), ''), v_booked, v_model, v_public, case when v_model = 'virtual_card' then v_comm end)
  returning id into v_id;
  return jsonb_build_object('id', v_id, 'code', v_code, 'nights', v_rooms * (v_out - v_in), 'amount', v_rooms * (v_out - v_in) * v_price,
    'deposit', v_dep, 'deposit_collected', case when v_dep_inv is null then 0 else v_dep_total end, 'entry_no', v_no);
end $function$
;
