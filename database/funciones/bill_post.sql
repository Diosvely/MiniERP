-- =====================================================================
-- erp.bill_post · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0106_bills_portfolio   →   la vigente es la de 0106_bills_portfolio
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.bill_post(p_company uuid, p_date date, p_desc text, p_doc text, p_lines jsonb, OUT entry_id uuid, OUT entry_no integer)
 RETURNS record
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
declare v_fy uuid; v_n int := 0; x jsonb;
begin
  select id into v_fy from erp.fiscal_years where company_id = p_company and p_date between starting_date and ending_date;
  if v_fy is null then raise exception 'No fiscal year for date %', p_date; end if;
  insert into erp.journal_entries (company_id, fiscal_year_id, posting_date, description, document_no)
  values (p_company, v_fy, p_date, left(p_desc, 250), left(p_doc, 60)) returning id into entry_id;
  for x in select * from jsonb_array_elements(p_lines) loop
    if coalesce((x->>'d')::numeric, 0) = 0 and coalesce((x->>'c')::numeric, 0) = 0 then continue; end if;
    v_n := v_n + 1;
    insert into erp.journal_lines (entry_id, company_id, line_no, gl_account_id, debit, credit, partner_id)
    values (entry_id, p_company, v_n, (x->>'a')::uuid, coalesce((x->>'d')::numeric, 0), coalesce((x->>'c')::numeric, 0),
            (x->>'p')::uuid);
  end loop;
  entry_no := erp.post_entry(entry_id);
end $function$
;
