-- =====================================================================
-- erp.usali_case_cardon · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0147_usali_statement   →   la vigente es la de 0147_usali_statement
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.usali_case_cardon(p_company uuid)
 RETURNS void
 LANGUAGE sql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
  insert into erp.usali_budget_accounts (company_id, concept, gl_account_id, weight)
  select p_company, x.concept, g.id, x.w
  from (select z.concept, z.acc, z.w from (values ('rooms', '70500001', 1::numeric), ('food_beverage', '70500002', 1), ('food_cost', '60000001', 1), ('commission', '62300001', 1), ('amenities', '60200001', 1), ('Energía', '62800001', 1),
                 ('Lavandería', '62900001', 1), ('Publicidad', '62700002', 1), ('Materiales de mantenimiento', '62200001', 1), ('Asesoría y oficina', '62900003', 1), ('Menaje y lencería', '62900002', 1),
                 ('Invitaciones a clientes', '62700001', 1), ('Seguros', '62500001', 1), ('Tributos locales', '63100001', 1), ('Intereses del préstamo', '66230001', 1), ('Amortización', '68100001', 1)) z(concept, acc, w)
        union all
        select q.concept, q.acc || lpad(d.n::text, 5, '0'), q.w from erp.hotel_case_data() k cross join lateral jsonb_array_elements_text(k->'personal') with ordinality d(v, n)
        cross join lateral (values ('Personal', '640', d.v::numeric * 0.76), ('Personal', '642', d.v::numeric * 0.24), ('Comidas de personal', '649', (k->'staff'->>(d.n::int - 1))::numeric)) q(concept, acc, w)) x
  join erp.gl_accounts g on g.company_id = p_company and g.account_no = x.acc
  where not exists (select 1 from erp.usali_budget_accounts a where a.company_id = p_company)
  on conflict do nothing;
$function$
;
