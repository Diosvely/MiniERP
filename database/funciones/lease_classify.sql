-- =====================================================================
-- erp.lease_classify · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0129_fixed_assets_leasing   →   la vigente es la de 0129_fixed_assets_leasing
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.lease_classify(p jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 IMMUTABLE
AS $function$
declare
  q text; v_yes text[] := '{}'; v_term int := nullif(p->>'term_months', '')::int; v_life int := nullif(p->>'life_months', '')::int;
  v_own boolean; v_opt boolean;
begin
  foreach q in array array['transfers_ownership', 'option_certain', 'major_part'] loop
    if p->q is null or jsonb_typeof(p->q) <> 'boolean' then
      raise exception 'Answer the 3 questions of the lease (yes or no): % is missing', q;
    end if;
    if (p->>q)::boolean then v_yes := v_yes || q; end if;
  end loop;
  v_own := (p->>'transfers_ownership')::boolean; v_opt := (p->>'option_certain')::boolean;
  return jsonb_build_object(
    'kind', case when cardinality(v_yes) > 0 then 'finance' else 'operating' end,
    'answers', jsonb_build_object('transfers_ownership', v_own, 'option_certain', v_opt, 'major_part', (p->>'major_part')::boolean),
    'yes', to_jsonb(v_yes), 'term_months', v_term, 'life_months', v_life,
    'term_share', case when v_term > 0 and v_life > 0 then round(v_term::numeric / v_life * 100, 1) end,
    'depreciation_months', case when v_life is null then null when v_own or v_opt then v_life else least(coalesce(v_term, v_life), v_life) end);
end $function$
;
