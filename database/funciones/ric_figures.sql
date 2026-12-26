-- =====================================================================
-- erp.ric_figures · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0145_ric_replacement_reserve   →   la vigente es la de 0145_ric_replacement_reserve
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.ric_figures(c jsonb, p_amount numeric)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare v_prev numeric := (c->>'base')::numeric - p_amount; v_comp numeric; v_tax numeric; v_net numeric; v_legal numeric; v_offset numeric; v_left numeric;
begin
  -- las bases negativas de otros años se restan después de la RIC (art. 26.1 LIS: el 70 %, y en todo caso un millón)
  v_comp := case when v_prev > 0 then least((c->>'tax_losses')::numeric, greatest(round(v_prev * 0.70, 2), least(v_prev, 1000000))) else 0 end;
  v_tax := case when c->>'rate' is not null then round(greatest(v_prev - v_comp, 0) * (c->>'rate')::numeric / 100, 2)
                else (erp.corporate_tax_quota((c->>'year')::int, c->>'regime', greatest(v_prev - v_comp, 0), (c->>'days')::int)->>'quota')::numeric end;
  v_net := (c->>'profit')::numeric - v_tax - (c->>'other_tax')::numeric;
  v_legal := coalesce((c->>'legal')::numeric, erp.equity_legal_reserve(c->>'form', (c->>'capital')::numeric, (c->>'reserve')::numeric, v_net));
  v_offset := least((c->>'prior_losses')::numeric, greatest(v_net - v_legal, 0));   -- lo que compensa pérdidas no va a reservas
  v_left := v_net - v_legal - v_offset - (c->>'dividend')::numeric;
  return jsonb_build_object('amount', p_amount, 'tax', v_tax, 'net', v_net, 'legal_reserve', v_legal, 'offset_losses', v_offset, 'dividend', (c->>'dividend')::numeric,
    'undistributed', v_left, 'cap', trunc(greatest(v_left, 0) * 0.90, 2), 'voluntary', v_left - p_amount);
end $function$
;
