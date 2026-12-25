-- =====================================================================
-- erp.delete_allotment_contract · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0144_hotel_allotments_virtual_card   →   la vigente es la de 0144_hotel_allotments_virtual_card
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.delete_allotment_contract(p_contract uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
declare c erp.allotment_contracts;
begin
  select * into c from erp.allotment_contracts where id = p_contract;
  if c.id is null or not erp.can_write(c.company_id) then raise exception 'No permission to change the allotments of this company'; end if;
  delete from erp.allotment_lines where contract_id = c.id;
  delete from erp.allotment_contracts where id = c.id;
  return jsonb_build_object('code', c.code);
end $function$
;
