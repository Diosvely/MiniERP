-- =====================================================================
-- erp.allotment_screen · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0144_hotel_allotments_virtual_card   →   la vigente es la de 0144_hotel_allotments_virtual_card
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.allotment_screen(p_company uuid, p_date date DEFAULT NULL::date, p_month date DEFAULT NULL::date)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare f date;
begin
  if p_company is null or not erp.can_read(p_company) then raise exception 'Company not found (or no permission)'; end if;
  f := date_trunc('month', coalesce(p_month, (select max(c.start_date) from erp.allotment_contracts c where c.company_id = p_company), erp.flash_default_date(p_company), current_date))::date;
  return erp.allotment_status(p_company, coalesce(p_date, (f + interval '1 month')::date - 1), f)
    || jsonb_build_object('all', (select coalesce(jsonb_agg(jsonb_build_object('id', c.id, 'code', c.code, 'partner', b.name, 'start_date', c.start_date, 'end_date', c.end_date, 'rooms', c.rooms) order by c.start_date, c.code), '[]')
                                  from erp.allotment_contracts c join erp.business_partners b on b.id = c.partner_id where c.company_id = p_company));
end $function$
;
