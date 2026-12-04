-- =====================================================================
-- erp.bill_account · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0106_bills_portfolio 0107_bills_discount_factoring   →   la vigente es la de 0107_bills_discount_factoring
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.bill_account(p_company uuid, p_root text, p_state text)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
declare v_prefix text; v_name text;
begin
  if p_root in ('401', '411') then
    v_prefix := p_root;
    v_name := case p_root when '401' then 'Proveedores, efectos comerciales a pagar' else 'Acreedores, efectos comerciales a pagar' end;
  elsif p_root = '432' then                                  -- 0107 · factoring con recurso
    v_prefix := '432'; v_name := 'Clientes, operaciones de factoring';
  else
    v_prefix := p_root || case p_state when 'portfolio' then '0' when 'discounted' then '1' when 'collection' then '2'
                                       when 'unpaid' then '5' end;
    v_name := case p_root when '431' then '' else 'Deudores, ' end
              || case p_state when 'portfolio' then 'efectos comerciales en cartera'
                              when 'discounted' then 'efectos comerciales descontados'
                              when 'collection' then 'efectos comerciales en gestión de cobro'
                              when 'unpaid' then 'efectos comerciales impagados' end;
    v_name := upper(left(v_name, 1)) || substr(v_name, 2);
  end if;
  return erp.adjust_account(p_company, v_prefix, v_name);
end $function$
;
