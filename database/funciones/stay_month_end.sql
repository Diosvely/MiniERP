-- =====================================================================
-- erp.stay_month_end · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0132_hotel_case   →   la vigente es la de 0132_hotel_case
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.stay_month_end(p_company uuid, p_year integer, p_month integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare
  v_from date; v_to date; v_fy erp.fiscal_years; s record; v_split jsonb; v_entry uuid; v_n int := 0; v_tot numeric := 0; x jsonb; v_l int;
begin
  if p_company is null or not erp.can_write(p_company) then raise exception 'No permission to register stays in this company'; end if;
  if p_month is null or p_month not between 1 and 12 then raise exception 'Choose a month from 1 to 12'; end if;
  v_from := make_date(p_year, p_month, 1); v_to := (v_from + interval '1 month')::date - 1;
  v_fy := erp.open_year_of(p_company, v_to);
  if (select status from erp.accounting_periods where fiscal_year_id = v_fy.id and v_to between starting_date and ending_date) <> 'open' then
    raise exception 'The month %/% is closed: reopen it first', lpad(p_month::text, 2, '0'), p_year;
  end if;
  perform pg_advisory_xact_lock(hashtext('stays/' || p_company));
  for s in select st.*, erp.stay_nights_in(st.check_in, st.check_out, v_from, v_to) as nights, bp.name as partner_name
           from erp.stays st join erp.business_partners bp on bp.id = st.partner_id
           where st.company_id = p_company and st.status in ('reserved', 'in_house')
             and erp.stay_nights_in(st.check_in, st.check_out, v_from, v_to) > 0
             and not exists (select 1 from erp.stay_accruals a where a.stay_id = st.id and a.year = p_year and a.month = p_month)
           order by st.check_in, st.code loop
    v_split := erp.bundle_split(s.bundle_id, s.rooms * s.nights * s.price);
    insert into erp.journal_entries (company_id, fiscal_year_id, posting_date, description, document_no)
    values (p_company, v_fy.id, v_to, 'Devengo de ' || s.nights || ' noches sin facturar · estancia ' || s.code, s.code) returning id into v_entry;
    insert into erp.journal_lines (entry_id, company_id, line_no, gl_account_id, debit, credit, partner_id, description)
    values (v_entry, p_company, 1, erp.adjust_account(p_company, '4309', 'Clientes, facturas pendientes de formalizar'),
            s.rooms * s.nights * s.price, 0, s.partner_id, 'Noches dormidas y no facturadas');
    v_l := 1;
    for x in select * from jsonb_array_elements(v_split) loop
      if (x->>'amount')::numeric <> 0 then
        v_l := v_l + 1;
        insert into erp.journal_lines (entry_id, company_id, line_no, gl_account_id, debit, credit, partner_id, description)
        values (v_entry, p_company, v_l, (x->>'account_id')::uuid, 0, (x->>'amount')::numeric, s.partner_id, x->>'name');
      end if;
    end loop;
    perform erp.post_entry(v_entry);
    insert into erp.stay_accruals (stay_id, company_id, year, month, nights, amount, entry_id)
    values (s.id, p_company, p_year, p_month, s.rooms * s.nights, s.rooms * s.nights * s.price, v_entry);
    update erp.stays set status = 'in_house' where id = s.id;
    v_n := v_n + 1; v_tot := v_tot + s.rooms * s.nights * s.price;
  end loop;
  return jsonb_build_object('stays', v_n, 'amount', v_tot);
end $function$
;
