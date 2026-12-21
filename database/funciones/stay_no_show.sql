-- =====================================================================
-- erp.stay_no_show · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0132_hotel_case   →   la vigente es la de 0132_hotel_case
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.stay_no_show(p_stay uuid, p_date date DEFAULT NULL::date)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare s erp.stays; v_date date; v_fy erp.fiscal_years; v_entry uuid; v_no int;
begin
  select * into s from erp.stays where id = p_stay;
  if s.id is null or not erp.can_write(s.company_id) then raise exception 'No permission to register stays in this company'; end if;
  perform pg_advisory_xact_lock(hashtext('stays/' || s.company_id));
  select * into s from erp.stays where id = p_stay;
  if s.status = 'invoiced' then raise exception 'Stay % is already invoiced: it cannot be a no-show', s.code; end if;
  if s.status = 'no_show' then raise exception 'Stay % is already a no-show', s.code; end if;
  if s.status <> 'reserved' then raise exception 'Only a reservation can be a no-show (stay % is %)', s.code, s.status; end if;
  v_date := coalesce(p_date, s.check_in);
  if v_date < s.check_in then raise exception 'A no-show is registered from the check-in date (%)', to_char(s.check_in, 'DD/MM/YYYY'); end if;
  if s.deposit > 0 then
    v_fy := erp.open_year_of(s.company_id, v_date);
    insert into erp.journal_entries (company_id, fiscal_year_id, posting_date, description, document_no)
    values (s.company_id, v_fy.id, v_date, 'No-show de la reserva ' || s.code || ': se retiene el depósito', s.code) returning id into v_entry;
    insert into erp.journal_lines (entry_id, company_id, line_no, gl_account_id, debit, credit, partner_id, description) values
      (v_entry, s.company_id, 1, erp.adjust_account(s.company_id, '438', 'Anticipos de clientes'), s.deposit, 0, s.partner_id, 'Depósito retenido'),
      (v_entry, s.company_id, 2, erp.adjust_account(s.company_id, '759', 'Ingresos por servicios diversos (no-show)'), 0, s.deposit, s.partner_id,
       'Indemnización por no presentarse (sin impuesto)');
    v_no := erp.post_entry(v_entry);
  end if;
  update erp.stays set status = 'no_show', no_show_entry_id = v_entry where id = s.id;
  return jsonb_build_object('stay', s.code, 'retained', s.deposit, 'entry_no', v_no);
end $function$
;
