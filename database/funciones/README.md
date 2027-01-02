# Funciones del esquema erp (versión vigente)

Generado por `scripts/volcar-funciones.sh` con las migraciones `0001` … `0167`.
No se edita a mano: el código fuente son las migraciones. Esto es para **estudiar** cada función en su forma
actual sin rastrear sus redefiniciones.

- **Versiones:** en cuántas migraciones se ha definido. Más de una = la regla ha cambiado; la historia está en
  los ADR y en el CHANGELOG.
- **Tipo:** *invoker* (se ejecuta con los permisos de quien llama: manda la RLS), *security definer* (con los del
  dueño: comprueba ella misma los permisos) o *trigger*.

1030 funciones.

| Función | Versiones | Vigente en | Tipo |
|---|---|---|---|
| [`abc_case_tabaiba`](abc_case_tabaiba.sql) | 1 | 0122_activity_based_costing | security definer |
| [`abc_month`](abc_month.sql) | 1 | 0122_activity_based_costing | security definer |
| [`abc_rate`](abc_rate.sql) | 1 | 0122_activity_based_costing | invoker |
| [`abc_unused`](abc_unused.sql) | 1 | 0122_activity_based_costing | invoker |
| [`accept_order`](accept_order.sql) | 1 | 0142_recipes_accept_order | security definer |
| [`accept_order_calc`](accept_order_calc.sql) | 1 | 0142_recipes_accept_order | invoker |
| [`accept_order_example`](accept_order_example.sql) | 1 | 0142_recipes_accept_order | invoker |
| [`account_balance_in_year`](account_balance_in_year.sql) | 1 | 0047_inventory_closing | invoker |
| [`account_matches`](account_matches.sql) | 1 | 0056_grader_fixes | invoker |
| [`account_moves_at`](account_moves_at.sql) | 1 | 0082_tax_dashboard | security definer |
| [`accrual_elapsed`](accrual_elapsed.sql) | 1 | 0043_year_end_adjustments | invoker |
| [`activity_days`](activity_days.sql) | 1 | 0146_seasonal_payroll | invoker |
| [`adjust_account`](adjust_account.sql) | 1 | 0043_year_end_adjustments | security definer |
| [`adjust_finish`](adjust_finish.sql) | 1 | 0043_year_end_adjustments | security definer |
| [`adjust_fiscal_year`](adjust_fiscal_year.sql) | 1 | 0043_year_end_adjustments | invoker |
| [`adjust_post`](adjust_post.sql) | 1 | 0043_year_end_adjustments | security definer |
| [`adjust_reverse`](adjust_reverse.sql) | 1 | 0043_year_end_adjustments | security definer |
| [`advance_account_ok`](advance_account_ok.sql) | 1 | 0105_bank_reconciliation | invoker |
| [`advance_nondeductible`](advance_nondeductible.sql) | 2 | 0167_currency_and_loans | invoker |
| [`advance_pending`](advance_pending.sql) | 5 | 0167_currency_and_loans | invoker |
| [`advance_pending_fc`](advance_pending_fc.sql) | 1 | 0167_currency_and_loans | invoker |
| [`advisory_case_data`](advisory_case_data.sql) | 1 | 0135_advisory_case | invoker |
| [`advisory_case_hours`](advisory_case_hours.sql) | 1 | 0135_advisory_case | security definer |
| [`advisory_case_mareta`](advisory_case_mareta.sql) | 2 | 0141_shorter_case_loads | security definer |
| [`advisory_case_month`](advisory_case_month.sql) | 2 | 0139_workforce_capacity | security definer |
| [`advisory_kpis`](advisory_kpis.sql) | 1 | 0135_advisory_case | security definer |
| [`af2_case_salsas`](af2_case_salsas.sql) | 2 | 0130_foreign_currency | security definer |
| [`aging`](aging.sql) | 2 | 0078_company_isolation | invoker |
| [`agreement_month_pay`](agreement_month_pay.sql) | 1 | 0146_seasonal_payroll | security definer |
| [`ai_allowed`](ai_allowed.sql) | 3 | 0085_permissions_ownership | security definer |
| [`ai_consume`](ai_consume.sql) | 3 | 0095_equity_and_company_rules | security definer |
| [`ai_context`](ai_context.sql) | 2 | 0027_members | security definer |
| [`ai_daily_limit`](ai_daily_limit.sql) | 1 | 0072_temporary_companies | security definer |
| [`ai_ratio_value`](ai_ratio_value.sql) | 1 | 0024_ai_context | invoker |
| [`ai_refund`](ai_refund.sql) | 2 | 0097_closing_ecpn_and_fixes | security definer |
| [`ai_status`](ai_status.sql) | 2 | 0072_temporary_companies | security definer |
| [`allotment_days`](allotment_days.sql) | 1 | 0144_hotel_allotments_virtual_card | security definer |
| [`allotment_screen`](allotment_screen.sql) | 1 | 0144_hotel_allotments_virtual_card | security definer |
| [`allotment_status`](allotment_status.sql) | 1 | 0144_hotel_allotments_virtual_card | security definer |
| [`apply_provision`](apply_provision.sql) | 1 | 0045_provisions | security definer |
| [`asset_account_pair`](asset_account_pair.sql) | 1 | 0041_fixed_assets | security definer |
| [`asset_accumulated_at`](asset_accumulated_at.sql) | 1 | 0041_fixed_assets | invoker |
| [`asset_cost_at`](asset_cost_at.sql) | 1 | 0046_asset_impairment | invoker |
| [`asset_depr_at`](asset_depr_at.sql) | 3 | 0165_assets_by_invoice_line | invoker |
| [`asset_depr_calc`](asset_depr_calc.sql) | 1 | 0165_assets_by_invoice_line | invoker |
| [`asset_event_check`](asset_event_check.sql) | 1 | 0046_asset_impairment | invoker |
| [`asset_exchange`](asset_exchange.sql) | 1 | 0129_fixed_assets_leasing | security definer |
| [`asset_exchange_preview`](asset_exchange_preview.sql) | 1 | 0129_fixed_assets_leasing | security definer |
| [`asset_impairment_account`](asset_impairment_account.sql) | 1 | 0046_asset_impairment | security definer |
| [`asset_impairment_at`](asset_impairment_at.sql) | 1 | 0046_asset_impairment | invoker |
| [`asset_months_at`](asset_months_at.sql) | 1 | 0046_asset_impairment | invoker |
| [`asset_net_value_at`](asset_net_value_at.sql) | 1 | 0046_asset_impairment | invoker |
| [`asset_operations_list`](asset_operations_list.sql) | 1 | 0129_fixed_assets_leasing | security definer |
| [`asset_posted`](asset_posted.sql) | 1 | 0041_fixed_assets | invoker |
| [`asset_result_account`](asset_result_account.sql) | 1 | 0041_fixed_assets | security definer |
| [`asset_tranche_at`](asset_tranche_at.sql) | 1 | 0046_asset_impairment | invoker |
| [`assign_account_department`](assign_account_department.sql) | 1 | 0132_hotel_case | security definer |
| [`assign_like_sales`](assign_like_sales.sql) | 1 | 0133_online_store_case | security definer |
| [`audit_lines`](audit_lines.sql) | 20 | 0166_warehouse_credits | security definer |
| [`audit_lines_checks`](audit_lines_checks.sql) | 7 | 0166_warehouse_credits | security definer |
| [`auto_match`](auto_match.sql) | 1 | 0105_bank_reconciliation | security definer |
| [`balance_anomalies`](balance_anomalies.sql) | 2 | 0074_report_simulation | invoker |
| [`balance_nature`](balance_nature.sql) | 1 | 0013_balance_rules | invoker |
| [`bank_account_of`](bank_account_of.sql) | 1 | 0132_hotel_case | security definer |
| [`bill_account`](bill_account.sql) | 2 | 0107_bills_discount_factoring | security definer |
| [`bill_bank_account`](bill_bank_account.sql) | 1 | 0107_bills_discount_factoring | security definer |
| [`bill_cash`](bill_cash.sql) | 1 | 0106_bills_portfolio | security definer |
| [`bill_check_settlement`](bill_check_settlement.sql) | 1 | 0107_bills_discount_factoring | invoker |
| [`bill_hours`](bill_hours.sql) | 1 | 0135_advisory_case | security definer |
| [`bill_label`](bill_label.sql) | 1 | 0106_bills_portfolio | invoker |
| [`bill_last_event`](bill_last_event.sql) | 1 | 0106_bills_portfolio | invoker |
| [`bill_post`](bill_post.sql) | 1 | 0106_bills_portfolio | security definer |
| [`bill_root`](bill_root.sql) | 1 | 0106_bills_portfolio | invoker |
| [`bill_state_account`](bill_state_account.sql) | 1 | 0107_bills_discount_factoring | security definer |
| [`bill_unpaid`](bill_unpaid.sql) | 3 | 0127_closing_cleanup | security definer |
| [`bill_unpaid_account`](bill_unpaid_account.sql) | 1 | 0127_closing_cleanup | security definer |
| [`bills_risk`](bills_risk.sql) | 1 | 0107_bills_discount_factoring | security definer |
| [`booking_curve_at`](booking_curve_at.sql) | 1 | 0143_hotel_bookings_daily_close | security definer |
| [`booking_forecast`](booking_forecast.sql) | 1 | 0143_hotel_bookings_daily_close | invoker |
| [`booking_screen`](booking_screen.sql) | 1 | 0143_hotel_bookings_daily_close | security definer |
| [`budget_at`](budget_at.sql) | 1 | 0136_budget_engines | invoker |
| [`budget_balance`](budget_balance.sql) | 1 | 0136_budget_engines | security definer |
| [`budget_build`](budget_build.sql) | 1 | 0136_budget_engines | security definer |
| [`budget_case_assumptions`](budget_case_assumptions.sql) | 1 | 0136_budget_engines | invoker |
| [`budget_case_model`](budget_case_model.sql) | 1 | 0136_budget_engines | security definer |
| [`budget_cash`](budget_cash.sql) | 1 | 0124_master_budget | security definer |
| [`budget_cash_at`](budget_cash_at.sql) | 1 | 0124_master_budget | security definer |
| [`budget_cash_build`](budget_cash_build.sql) | 2 | 0125_management_forecast | security definer |
| [`budget_cash_case_salsas`](budget_cash_case_salsas.sql) | 3 | 0126_forecast_accuracy | security definer |
| [`budget_cash_date`](budget_cash_date.sql) | 1 | 0124_master_budget | invoker |
| [`budget_cash_follow_standards`](budget_cash_follow_standards.sql) | 1 | 0124_master_budget | trigger |
| [`budget_cash_row`](budget_cash_row.sql) | 1 | 0124_master_budget | invoker |
| [`budget_cash_rule_defaults`](budget_cash_rule_defaults.sql) | 2 | 0125_management_forecast | invoker |
| [`budget_cash_rules_of`](budget_cash_rules_of.sql) | 1 | 0124_master_budget | security definer |
| [`budget_check_assumptions`](budget_check_assumptions.sql) | 1 | 0136_budget_engines | invoker |
| [`budget_check_engine`](budget_check_engine.sql) | 1 | 0136_budget_engines | security definer |
| [`budget_check_range`](budget_check_range.sql) | 1 | 0136_budget_engines | invoker |
| [`budget_due`](budget_due.sql) | 1 | 0136_budget_engines | invoker |
| [`budget_engine_construction`](budget_engine_construction.sql) | 2 | 0138_daily_flash | security definer |
| [`budget_engine_hotel`](budget_engine_hotel.sql) | 1 | 0136_budget_engines | security definer |
| [`budget_engine_online`](budget_engine_online.sql) | 1 | 0136_budget_engines | security definer |
| [`budget_engine_retail`](budget_engine_retail.sql) | 1 | 0136_budget_engines | security definer |
| [`budget_engine_services`](budget_engine_services.sql) | 1 | 0136_budget_engines | security definer |
| [`budget_flexible`](budget_flexible.sql) | 1 | 0124_master_budget | security definer |
| [`budget_get`](budget_get.sql) | 1 | 0115_budget | security definer |
| [`budget_items_at`](budget_items_at.sql) | 1 | 0136_budget_engines | security definer |
| [`budget_lines_guard`](budget_lines_guard.sql) | 1 | 0115_budget | trigger |
| [`budget_model_cash`](budget_model_cash.sql) | 1 | 0136_budget_engines | security definer |
| [`budget_model_defaults`](budget_model_defaults.sql) | 1 | 0136_budget_engines | security definer |
| [`budget_model_fill`](budget_model_fill.sql) | 1 | 0136_budget_engines | security definer |
| [`budget_model_get`](budget_model_get.sql) | 2 | 0138_daily_flash | security definer |
| [`budget_model_kpis`](budget_model_kpis.sql) | 1 | 0136_budget_engines | security definer |
| [`budget_month_variance`](budget_month_variance.sql) | 2 | 0119_labour_variance | security definer |
| [`budget_opening`](budget_opening.sql) | 1 | 0136_budget_engines | security definer |
| [`budget_part`](budget_part.sql) | 1 | 0136_budget_engines | invoker |
| [`budget_pyg`](budget_pyg.sql) | 1 | 0115_budget | security definer |
| [`budget_sales_lines`](budget_sales_lines.sql) | 1 | 0115_budget | security definer |
| [`budget_vs_actual`](budget_vs_actual.sql) | 1 | 0115_budget | security definer |
| [`budget_working_capital`](budget_working_capital.sql) | 1 | 0124_master_budget | security definer |
| [`bundle_split`](bundle_split.sql) | 1 | 0132_hotel_case | security definer |
| [`bundle_split_amounts`](bundle_split_amounts.sql) | 1 | 0132_hotel_case | invoker |
| [`bundles_list`](bundles_list.sql) | 1 | 0132_hotel_case | security definer |
| [`business_combination`](business_combination.sql) | 1 | 0129_fixed_assets_leasing | security definer |
| [`business_combination_preview`](business_combination_preview.sql) | 1 | 0129_fixed_assets_leasing | security definer |
| [`calendar_days`](calendar_days.sql) | 1 | 0138_daily_flash | security definer |
| [`calendar_default`](calendar_default.sql) | 1 | 0138_daily_flash | security definer |
| [`calendar_holidays`](calendar_holidays.sql) | 1 | 0138_daily_flash | invoker |
| [`calendar_template`](calendar_template.sql) | 1 | 0138_daily_flash | invoker |
| [`calendar_year`](calendar_year.sql) | 1 | 0138_daily_flash | security definer |
| [`call_up`](call_up.sql) | 1 | 0146_seasonal_payroll | security definer |
| [`call_up_queue`](call_up_queue.sql) | 1 | 0146_seasonal_payroll | security definer |
| [`can_manage_access`](can_manage_access.sql) | 1 | 0085_permissions_ownership | security definer |
| [`can_read`](can_read.sql) | 2 | 0007_demo_and_limits | security definer |
| [`can_report`](can_report.sql) | 1 | 0077_large_companies | security definer |
| [`can_use_ai`](can_use_ai.sql) | 1 | 0024_ai_context | invoker |
| [`can_write`](can_write.sql) | 3 | 0015_guest_access | invoker |
| [`cancel_accrual`](cancel_accrual.sql) | 1 | 0043_year_end_adjustments | security definer |
| [`cancel_asset_impairment`](cancel_asset_impairment.sql) | 1 | 0046_asset_impairment | security definer |
| [`cancel_call_up`](cancel_call_up.sql) | 1 | 0146_seasonal_payroll | security definer |
| [`cancel_cash_transfer`](cancel_cash_transfer.sql) | 1 | 0103_treasury_accounts_transfers_advances | security definer |
| [`cancel_depreciation`](cancel_depreciation.sql) | 1 | 0041_fixed_assets | security definer |
| [`cancel_disposal`](cancel_disposal.sql) | 4 | 0165_assets_by_invoice_line | security definer |
| [`cancel_impairment`](cancel_impairment.sql) | 2 | 0137_errors_estimates_related | security definer |
| [`cancel_inventory`](cancel_inventory.sql) | 1 | 0047_inventory_closing | security definer |
| [`cancel_payment`](cancel_payment.sql) | 5 | 0167_currency_and_loans | security definer |
| [`cancel_payroll`](cancel_payroll.sql) | 2 | 0118_payroll_termination | security definer |
| [`cancel_pro_rata_regularization`](cancel_pro_rata_regularization.sql) | 1 | 0020_pro_rata | invoker |
| [`cancel_provision_movement`](cancel_provision_movement.sql) | 1 | 0045_provisions | security definer |
| [`cancel_tax_settlement`](cancel_tax_settlement.sql) | 1 | 0012_tax_settlement | invoker |
| [`cancel_write_off`](cancel_write_off.sql) | 1 | 0043_year_end_adjustments | security definer |
| [`capacity_balance`](capacity_balance.sql) | 2 | 0146_seasonal_payroll | security definer |
| [`capacity_case_mareta`](capacity_case_mareta.sql) | 1 | 0139_workforce_capacity | security definer |
| [`capacity_case_salsas`](capacity_case_salsas.sql) | 1 | 0139_workforce_capacity | security definer |
| [`capacity_core`](capacity_core.sql) | 3 | 0146_seasonal_payroll | security definer |
| [`capacity_load`](capacity_load.sql) | 3 | 0146_seasonal_payroll | security definer |
| [`capacity_loss`](capacity_loss.sql) | 1 | 0139_workforce_capacity | invoker |
| [`capacity_options`](capacity_options.sql) | 2 | 0146_seasonal_payroll | security definer |
| [`capacity_over_norm`](capacity_over_norm.sql) | 1 | 0139_workforce_capacity | invoker |
| [`capacity_overtime`](capacity_overtime.sql) | 2 | 0146_seasonal_payroll | security definer |
| [`capacity_overtime_cost`](capacity_overtime_cost.sql) | 2 | 0146_seasonal_payroll | invoker |
| [`capacity_people`](capacity_people.sql) | 2 | 0146_seasonal_payroll | security definer |
| [`capacity_reading`](capacity_reading.sql) | 2 | 0146_seasonal_payroll | security definer |
| [`capacity_settings_of`](capacity_settings_of.sql) | 1 | 0139_workforce_capacity | security definer |
| [`capacity_setup`](capacity_setup.sql) | 2 | 0146_seasonal_payroll | security definer |
| [`capacity_share`](capacity_share.sql) | 1 | 0139_workforce_capacity | invoker |
| [`capacity_ss_pct`](capacity_ss_pct.sql) | 1 | 0139_workforce_capacity | security definer |
| [`capacity_temp_cost`](capacity_temp_cost.sql) | 1 | 0139_workforce_capacity | invoker |
| [`card_fee`](card_fee.sql) | 1 | 0131_retail_case | invoker |
| [`case_balance`](case_balance.sql) | 1 | 0066_complete_case | invoker |
| [`case_compare`](case_compare.sql) | 5 | 0164_withholdings_when_due | invoker |
| [`case_continue`](case_continue.sql) | 8 | 0141_shorter_case_loads | security definer |
| [`case_entry`](case_entry.sql) | 1 | 0066_complete_case | invoker |
| [`case_invoice`](case_invoice.sql) | 1 | 0066_complete_case | invoker |
| [`case_mark`](case_mark.sql) | 1 | 0067_case_screen | security definer |
| [`case_payment`](case_payment.sql) | 3 | 0135_advisory_case | invoker |
| [`case_progress`](case_progress.sql) | 2 | 0137_errors_estimates_related | invoker |
| [`cash_balance`](cash_balance.sql) | 1 | 0103_treasury_accounts_transfers_advances | security definer |
| [`cash_check`](cash_check.sql) | 2 | 0104_treasury_forecast | security definer |
| [`cash_customer`](cash_customer.sql) | 1 | 0133_online_store_case | security definer |
| [`cash_cycle`](cash_cycle.sql) | 2 | 0112_process_costing_wip | security definer |
| [`cash_flow_check`](cash_flow_check.sql) | 3 | 0074_report_simulation | security definer |
| [`cash_flow_statement`](cash_flow_statement.sql) | 2 | 0074_report_simulation | security definer |
| [`cash_forecast`](cash_forecast.sql) | 1 | 0104_treasury_forecast | security definer |
| [`cash_forecast_rows`](cash_forecast_rows.sql) | 4 | 0164_withholdings_when_due | security definer |
| [`cash_moves_at`](cash_moves_at.sql) | 1 | 0081_treasury_dashboard | security definer |
| [`cf_account_flows`](cf_account_flows.sql) | 2 | 0066_complete_case | security definer |
| [`cf_account_map`](cf_account_map.sql) | 1 | 0022_cash_flow | invoker |
| [`cf_cash`](cf_cash.sql) | 5 | 0078_company_isolation | security definer |
| [`cf_detail`](cf_detail.sql) | 1 | 0022_cash_flow | security definer |
| [`cf_direct_detail`](cf_direct_detail.sql) | 2 | 0066_complete_case | security definer |
| [`cf_entry_cash`](cf_entry_cash.sql) | 5 | 0078_company_isolation | security definer |
| [`cf_indirect_detail`](cf_indirect_detail.sql) | 1 | 0022_cash_flow | security definer |
| [`cf_line_accounts`](cf_line_accounts.sql) | 2 | 0074_report_simulation | security definer |
| [`cf_line_flows`](cf_line_flows.sql) | 6 | 0103_treasury_accounts_transfers_advances | security definer |
| [`charge_virtual_card`](charge_virtual_card.sql) | 1 | 0144_hotel_allotments_virtual_card | security definer |
| [`chat_departments`](chat_departments.sql) | 1 | 0153_chat_departments | security definer |
| [`chat_money`](chat_money.sql) | 1 | 0154_chat_taxes | invoker |
| [`chat_taxes`](chat_taxes.sql) | 4 | 0164_withholdings_when_due | security definer |
| [`chat_tool`](chat_tool.sql) | 5 | 0163_intra_eu_periods | security definer |
| [`check_advance_credit`](check_advance_credit.sql) | 1 | 0160_refunds_and_locks | invoker |
| [`check_advance_date`](check_advance_date.sql) | 1 | 0159_advances_numbering | invoker |
| [`check_advance_line`](check_advance_line.sql) | 2 | 0105_bank_reconciliation | invoker |
| [`check_advance_return`](check_advance_return.sql) | 1 | 0160_refunds_and_locks | invoker |
| [`check_payment_applications`](check_payment_applications.sql) | 2 | 0130_foreign_currency | invoker |
| [`check_statement_period`](check_statement_period.sql) | 1 | 0105_bank_reconciliation | security definer |
| [`check_tax_account`](check_tax_account.sql) | 1 | 0010_tax_setup | invoker |
| [`cleanup_guests`](cleanup_guests.sql) | 2 | 0034_web_usage | security definer |
| [`close_cost_month`](close_cost_month.sql) | 2 | 0112_process_costing_wip | security definer |
| [`close_fiscal_year`](close_fiscal_year.sql) | 3 | 0097_closing_ecpn_and_fixes | invoker |
| [`close_month`](close_month.sql) | 1 | 0069_monthly_accounting | security definer |
| [`close_reconciliation`](close_reconciliation.sql) | 1 | 0105_bank_reconciliation | security definer |
| [`closing_checklist`](closing_checklist.sql) | 10 | 0167_currency_and_loans | invoker |
| [`closing_equity_name`](closing_equity_name.sql) | 1 | 0097_closing_ecpn_and_fixes | invoker |
| [`closing_equity_target`](closing_equity_target.sql) | 1 | 0097_closing_ecpn_and_fixes | invoker |
| [`collection_days`](collection_days.sql) | 1 | 0144_hotel_allotments_virtual_card | invoker |
| [`company_access`](company_access.sql) | 2 | 0085_permissions_ownership | security definer |
| [`company_fingerprint`](company_fingerprint.sql) | 1 | 0086_synthetic_companies | invoker |
| [`company_tax_type`](company_tax_type.sql) | 1 | 0082_tax_dashboard | invoker |
| [`concept_norms`](concept_norms.sql) | 1 | 0155_ontology | invoker |
| [`concepts_for_account`](concepts_for_account.sql) | 1 | 0038_concepts | invoker |
| [`construction_case_data`](construction_case_data.sql) | 1 | 0134_construction_case | invoker |
| [`construction_case_jable`](construction_case_jable.sql) | 2 | 0135_advisory_case | security definer |
| [`construction_case_month`](construction_case_month.sql) | 1 | 0134_construction_case | security definer |
| [`construction_kpis`](construction_kpis.sql) | 2 | 0135_advisory_case | security definer |
| [`contract_certify`](contract_certify.sql) | 2 | 0135_advisory_case | security definer |
| [`contract_close`](contract_close.sql) | 1 | 0134_construction_case | security definer |
| [`contract_figures`](contract_figures.sql) | 2 | 0135_advisory_case | security definer |
| [`contract_income`](contract_income.sql) | 1 | 0134_construction_case | invoker |
| [`contract_invoice_payload`](contract_invoice_payload.sql) | 1 | 0134_construction_case | invoker |
| [`contract_month_end`](contract_month_end.sql) | 2 | 0135_advisory_case | security definer |
| [`contract_progress`](contract_progress.sql) | 1 | 0134_construction_case | invoker |
| [`contract_provision`](contract_provision.sql) | 1 | 0134_construction_case | invoker |
| [`contract_revise`](contract_revise.sql) | 2 | 0135_advisory_case | security definer |
| [`contracts_month`](contracts_month.sql) | 2 | 0135_advisory_case | security definer |
| [`contribution_per_order`](contribution_per_order.sql) | 1 | 0133_online_store_case | invoker |
| [`control_rule_for`](control_rule_for.sql) | 1 | 0036_controlled_accounts | invoker |
| [`controlled_lines`](controlled_lines.sql) | 1 | 0036_controlled_accounts | invoker |
| [`copy_agreement`](copy_agreement.sql) | 3 | 0146_seasonal_payroll | security definer |
| [`corporate_tax_calc`](corporate_tax_calc.sql) | 3 | 0091_corporate_tax_fixes | invoker |
| [`corporate_tax_cancel`](corporate_tax_cancel.sql) | 1 | 0058_corporate_tax_posting | security definer |
| [`corporate_tax_draft`](corporate_tax_draft.sql) | 1 | 0057_corporate_tax | security definer |
| [`corporate_tax_entry`](corporate_tax_entry.sql) | 1 | 0058_corporate_tax_posting | security definer |
| [`corporate_tax_include`](corporate_tax_include.sql) | 2 | 0145_ric_replacement_reserve | security definer |
| [`corporate_tax_loss_carryforwards`](corporate_tax_loss_carryforwards.sql) | 1 | 0057_corporate_tax | invoker |
| [`corporate_tax_manual`](corporate_tax_manual.sql) | 1 | 0057_corporate_tax | security definer |
| [`corporate_tax_pending`](corporate_tax_pending.sql) | 1 | 0057_corporate_tax | invoker |
| [`corporate_tax_period`](corporate_tax_period.sql) | 1 | 0091_corporate_tax_fixes | security definer |
| [`corporate_tax_post`](corporate_tax_post.sql) | 3 | 0145_ric_replacement_reserve | security definer |
| [`corporate_tax_prepare`](corporate_tax_prepare.sql) | 1 | 0057_corporate_tax | security definer |
| [`corporate_tax_proposals`](corporate_tax_proposals.sql) | 5 | 0145_ric_replacement_reserve | invoker |
| [`corporate_tax_quota`](corporate_tax_quota.sql) | 2 | 0091_corporate_tax_fixes | invoker |
| [`corporate_tax_regime_hint`](corporate_tax_regime_hint.sql) | 3 | 0100_regime_new_company_and_partner_guard | invoker |
| [`corporate_tax_settings`](corporate_tax_settings.sql) | 1 | 0057_corporate_tax | security definer |
| [`cost_activity`](cost_activity.sql) | 1 | 0113_standard_costing | security definer |
| [`cost_allocations`](cost_allocations.sql) | 5 | 0119_labour_variance | security definer |
| [`cost_case_salsas`](cost_case_salsas.sql) | 5 | 0116_payroll_agreement | invoker |
| [`cost_case_salsas_april`](cost_case_salsas_april.sql) | 1 | 0119_labour_variance | security definer |
| [`cost_case_salsas_budget`](cost_case_salsas_budget.sql) | 2 | 0124_master_budget | security definer |
| [`cost_case_salsas_labour_standards`](cost_case_salsas_labour_standards.sql) | 1 | 0119_labour_variance | security definer |
| [`cost_case_salsas_payroll`](cost_case_salsas_payroll.sql) | 6 | 0125_management_forecast | security definer |
| [`cost_case_salsas_standards`](cost_case_salsas_standards.sql) | 1 | 0113_standard_costing | security definer |
| [`cost_default_behavior`](cost_default_behavior.sql) | 1 | 0113_standard_costing | invoker |
| [`cost_has_payroll`](cost_has_payroll.sql) | 1 | 0119_labour_variance | security definer |
| [`cost_margin`](cost_margin.sql) | 2 | 0119_labour_variance | security definer |
| [`cost_month_calc`](cost_month_calc.sql) | 6 | 0166_warehouse_credits | security definer |
| [`cost_month_inputs`](cost_month_inputs.sql) | 3 | 0166_warehouse_credits | security definer |
| [`cost_payroll_labour`](cost_payroll_labour.sql) | 1 | 0119_labour_variance | security definer |
| [`cost_payroll_summary`](cost_payroll_summary.sql) | 1 | 0119_labour_variance | security definer |
| [`cost_prev_month`](cost_prev_month.sql) | 1 | 0112_process_costing_wip | security definer |
| [`cost_put_standards`](cost_put_standards.sql) | 2 | 0119_labour_variance | security definer |
| [`cost_standard_lines`](cost_standard_lines.sql) | 1 | 0113_standard_costing | security definer |
| [`cost_standard_sheet`](cost_standard_sheet.sql) | 2 | 0119_labour_variance | security definer |
| [`cost_step`](cost_step.sql) | 1 | 0112_process_costing_wip | invoker |
| [`cost_subactivity`](cost_subactivity.sql) | 2 | 0119_labour_variance | security definer |
| [`cost_variable_lines`](cost_variable_lines.sql) | 1 | 0114_contribution_margin | security definer |
| [`cost_variation_entry`](cost_variation_entry.sql) | 1 | 0112_process_costing_wip | security definer |
| [`counts_in_reports`](counts_in_reports.sql) | 1 | 0074_report_simulation | invoker |
| [`create_accrual`](create_accrual.sql) | 2 | 0159_advances_numbering | security definer |
| [`create_bill`](create_bill.sql) | 1 | 0106_bills_portfolio | security definer |
| [`create_budget`](create_budget.sql) | 2 | 0119_labour_variance | security definer |
| [`create_case_company`](create_case_company.sql) | 1 | 0067_case_screen | invoker |
| [`create_fiscal_year`](create_fiscal_year.sql) | 1 | 0001_core | invoker |
| [`create_fixed_asset`](create_fixed_asset.sql) | 3 | 0165_assets_by_invoice_line | security definer |
| [`create_partner`](create_partner.sql) | 2 | 0134_construction_case | invoker |
| [`create_posting_account`](create_posting_account.sql) | 1 | 0002_chart_of_accounts | invoker |
| [`create_provision`](create_provision.sql) | 3 | 0159_advances_numbering | security definer |
| [`create_synthetic_company`](create_synthetic_company.sql) | 2 | 0087_synthetic_batches | invoker |
| [`credit_asset_options`](credit_asset_options.sql) | 1 | 0165_assets_by_invoice_line | invoker |
| [`credit_memo_period`](credit_memo_period.sql) | 1 | 0161_tax_year_end | invoker |
| [`cycle_accounts`](cycle_accounts.sql) | 1 | 0109_horizontal_cycle_nof | security definer |
| [`daily_close`](daily_close.sql) | 1 | 0143_hotel_bookings_daily_close | security definer |
| [`daily_flash`](daily_flash.sql) | 1 | 0138_daily_flash | security definer |
| [`daily_plan`](daily_plan.sql) | 1 | 0138_daily_flash | security definer |
| [`daily_sales_month`](daily_sales_month.sql) | 2 | 0133_online_store_case | security definer |
| [`dash_metric_values`](dash_metric_values.sql) | 4 | 0082_tax_dashboard | invoker |
| [`dash_month_ends`](dash_month_ends.sql) | 1 | 0075_dashboards | invoker |
| [`dash_quarters`](dash_quarters.sql) | 1 | 0082_tax_dashboard | invoker |
| [`dash_ranking`](dash_ranking.sql) | 2 | 0084_quality_dashboard | security definer |
| [`dash_ranking_card`](dash_ranking_card.sql) | 2 | 0084_quality_dashboard | invoker |
| [`dashboard_data`](dashboard_data.sql) | 6 | 0101_story_dashboards_and_ratio_cards | invoker |
| [`decide_case`](decide_case.sql) | 1 | 0123_short_term_decisions | invoker |
| [`decide_drop_line`](decide_drop_line.sql) | 1 | 0123_short_term_decisions | security definer |
| [`decide_line`](decide_line.sql) | 1 | 0123_short_term_decisions | invoker |
| [`decide_make_or_buy`](decide_make_or_buy.sql) | 1 | 0123_short_term_decisions | security definer |
| [`decide_min_price`](decide_min_price.sql) | 1 | 0123_short_term_decisions | security definer |
| [`decide_num`](decide_num.sql) | 1 | 0123_short_term_decisions | invoker |
| [`decide_order_costs`](decide_order_costs.sql) | 1 | 0123_short_term_decisions | invoker |
| [`decide_order_request`](decide_order_request.sql) | 1 | 0142_recipes_accept_order | security definer |
| [`decide_params`](decide_params.sql) | 1 | 0123_short_term_decisions | invoker |
| [`decide_scarce_plan`](decide_scarce_plan.sql) | 1 | 0123_short_term_decisions | invoker |
| [`decide_scarce_resource`](decide_scarce_resource.sql) | 1 | 0123_short_term_decisions | security definer |
| [`decide_special_order`](decide_special_order.sql) | 1 | 0123_short_term_decisions | security definer |
| [`decide_totals`](decide_totals.sql) | 1 | 0123_short_term_decisions | invoker |
| [`delete_allotment_contract`](delete_allotment_contract.sql) | 1 | 0144_hotel_allotments_virtual_card | security definer |
| [`delete_company`](delete_company.sql) | 1 | 0004_journal_entries | security definer |
| [`delete_company_step`](delete_company_step.sql) | 12 | 0072_temporary_companies | security definer |
| [`delete_draft`](delete_draft.sql) | 1 | 0070_entries_screen | security definer |
| [`delete_forecast_item`](delete_forecast_item.sql) | 1 | 0104_treasury_forecast | security definer |
| [`delete_operation_forecast`](delete_operation_forecast.sql) | 1 | 0143_hotel_bookings_daily_close | security definer |
| [`delete_order_request`](delete_order_request.sql) | 1 | 0142_recipes_accept_order | security definer |
| [`delete_production_report`](delete_production_report.sql) | 1 | 0138_daily_flash | security definer |
| [`delete_productivity_norm`](delete_productivity_norm.sql) | 1 | 0139_workforce_capacity | security definer |
| [`delete_recipe`](delete_recipe.sql) | 1 | 0142_recipes_accept_order | security definer |
| [`delete_ric_investment`](delete_ric_investment.sql) | 1 | 0145_ric_replacement_reserve | security definer |
| [`delete_statement`](delete_statement.sql) | 1 | 0105_bank_reconciliation | security definer |
| [`delete_timesheet`](delete_timesheet.sql) | 1 | 0135_advisory_case | security definer |
| [`delete_workforce_person`](delete_workforce_person.sql) | 1 | 0139_workforce_capacity | security definer |
| [`department_account`](department_account.sql) | 1 | 0132_hotel_case | security definer |
| [`departmental_pl`](departmental_pl.sql) | 1 | 0132_hotel_case | security definer |
| [`depreciation_schedule`](depreciation_schedule.sql) | 2 | 0046_asset_impairment | invoker |
| [`discount_bills`](discount_bills.sql) | 1 | 0107_bills_discount_factoring | security definer |
| [`dispose_asset`](dispose_asset.sql) | 4 | 0165_assets_by_invoice_line | security definer |
| [`draft_problem`](draft_problem.sql) | 1 | 0070_entries_screen | security definer |
| [`draft_ready`](draft_ready.sql) | 1 | 0074_report_simulation | security definer |
| [`employee_productivity_bonus`](employee_productivity_bonus.sql) | 1 | 0139_workforce_capacity | security definer |
| [`enable_reverse_charge_sale`](enable_reverse_charge_sale.sql) | 1 | 0134_construction_case | security definer |
| [`end_activity`](end_activity.sql) | 1 | 0146_seasonal_payroll | security definer |
| [`ensure_tax_account`](ensure_tax_account.sql) | 1 | 0010_tax_setup | invoker |
| [`entries_list`](entries_list.sql) | 1 | 0070_entries_screen | security definer |
| [`entry_controlled_lines`](entry_controlled_lines.sql) | 1 | 0036_controlled_accounts | invoker |
| [`entry_is_manual`](entry_is_manual.sql) | 25 | 0143_hotel_bookings_daily_close | security definer |
| [`entry_source`](entry_source.sql) | 3 | 0112_process_costing_wip | security definer |
| [`entry_tutor_context`](entry_tutor_context.sql) | 3 | 0033_withholding_rules | security definer |
| [`equity_bal`](equity_bal.sql) | 2 | 0061_equity_integration | invoker |
| [`equity_bank`](equity_bank.sql) | 1 | 0060_equity_operations | security definer |
| [`equity_call`](equity_call.sql) | 1 | 0060_equity_operations | security definer |
| [`equity_cancel`](equity_cancel.sql) | 1 | 0060_equity_operations | security definer |
| [`equity_capital_increase`](equity_capital_increase.sql) | 1 | 0060_equity_operations | security definer |
| [`equity_capital_reduction`](equity_capital_reduction.sql) | 2 | 0095_equity_and_company_rules | security definer |
| [`equity_distribution`](equity_distribution.sql) | 2 | 0145_ric_replacement_reserve | security definer |
| [`equity_distribution_preview`](equity_distribution_preview.sql) | 3 | 0145_ric_replacement_reserve | security definer |
| [`equity_dividend_payment`](equity_dividend_payment.sql) | 1 | 0060_equity_operations | security definer |
| [`equity_entry`](equity_entry.sql) | 1 | 0060_equity_operations | security definer |
| [`equity_incorporation`](equity_incorporation.sql) | 2 | 0156_solid_base | security definer |
| [`equity_interim_dividend`](equity_interim_dividend.sql) | 1 | 0060_equity_operations | security definer |
| [`equity_interim_preview`](equity_interim_preview.sql) | 2 | 0095_equity_and_company_rules | security definer |
| [`equity_legal_reserve`](equity_legal_reserve.sql) | 1 | 0060_equity_operations | invoker |
| [`equity_line`](equity_line.sql) | 1 | 0060_equity_operations | invoker |
| [`equity_loss_offset`](equity_loss_offset.sql) | 2 | 0095_equity_and_company_rules | security definer |
| [`equity_net_worth`](equity_net_worth.sql) | 1 | 0060_equity_operations | invoker |
| [`equity_reserves_to_capital`](equity_reserves_to_capital.sql) | 1 | 0060_equity_operations | security definer |
| [`equity_save`](equity_save.sql) | 1 | 0060_equity_operations | security definer |
| [`equity_start`](equity_start.sql) | 2 | 0159_advances_numbering | security definer |
| [`equity_statement`](equity_statement.sql) | 2 | 0097_closing_ecpn_and_fixes | security definer |
| [`equity_statement_column`](equity_statement_column.sql) | 1 | 0065_grants_integration | invoker |
| [`equity_statement_lines`](equity_statement_lines.sql) | 1 | 0065_grants_integration | security definer |
| [`equity_status`](equity_status.sql) | 1 | 0060_equity_operations | security definer |
| [`estimate_change`](estimate_change.sql) | 1 | 0137_errors_estimates_related | security definer |
| [`estimate_change_preview`](estimate_change_preview.sql) | 1 | 0137_errors_estimates_related | security definer |
| [`eu_line_waits`](eu_line_waits.sql) | 1 | 0163_intra_eu_periods | invoker |
| [`eu_nature`](eu_nature.sql) | 1 | 0163_intra_eu_periods | invoker |
| [`eu_nature_of`](eu_nature_of.sql) | 1 | 0163_intra_eu_periods | invoker |
| [`eu_supply_date`](eu_supply_date.sql) | 1 | 0163_intra_eu_periods | invoker |
| [`expense_behaviour_apply`](expense_behaviour_apply.sql) | 1 | 0114_contribution_margin | security definer |
| [`expense_behaviour_defaults`](expense_behaviour_defaults.sql) | 2 | 0115_budget | invoker |
| [`expense_behaviour_list`](expense_behaviour_list.sql) | 1 | 0114_contribution_margin | security definer |
| [`expense_behaviour_of`](expense_behaviour_of.sql) | 1 | 0114_contribution_margin | security definer |
| [`expense_label`](expense_label.sql) | 1 | 0115_budget | security definer |
| [`expense_scope`](expense_scope.sql) | 1 | 0114_contribution_margin | invoker |
| [`export_authorize`](export_authorize.sql) | 1 | 0148_public_export_api | security definer |
| [`export_catalog`](export_catalog.sql) | 1 | 0148_public_export_api | security definer |
| [`export_cleanup`](export_cleanup.sql) | 1 | 0148_public_export_api | security definer |
| [`export_control`](export_control.sql) | 3 | 0151_ask_your_company | security definer |
| [`export_cursor`](export_cursor.sql) | 1 | 0148_public_export_api | invoker |
| [`export_cursor_read`](export_cursor_read.sql) | 1 | 0148_public_export_api | invoker |
| [`export_key_create`](export_key_create.sql) | 1 | 0148_public_export_api | invoker |
| [`export_key_revoke`](export_key_revoke.sql) | 1 | 0148_public_export_api | invoker |
| [`export_keys_list`](export_keys_list.sql) | 1 | 0148_public_export_api | invoker |
| [`export_log_add`](export_log_add.sql) | 1 | 0148_public_export_api | security definer |
| [`export_now`](export_now.sql) | 1 | 0148_public_export_api | invoker |
| [`export_page`](export_page.sql) | 1 | 0148_public_export_api | security definer |
| [`export_tombstones_page`](export_tombstones_page.sql) | 1 | 0148_public_export_api | security definer |
| [`fa_account`](fa_account.sql) | 1 | 0128_financial_assets | security definer |
| [`fa_case_salsas`](fa_case_salsas.sql) | 2 | 0129_fixed_assets_leasing | security definer |
| [`fa_effective_rate`](fa_effective_rate.sql) | 1 | 0128_financial_assets | invoker |
| [`fa_impairment_accounts`](fa_impairment_accounts.sql) | 1 | 0128_financial_assets | security definer |
| [`fa_interest_calc`](fa_interest_calc.sql) | 1 | 0128_financial_assets | security definer |
| [`fa_months`](fa_months.sql) | 1 | 0128_financial_assets | invoker |
| [`fa_open`](fa_open.sql) | 1 | 0128_financial_assets | security definer |
| [`fa_overview`](fa_overview.sql) | 1 | 0128_financial_assets | security definer |
| [`fa_post_dividend`](fa_post_dividend.sql) | 1 | 0128_financial_assets | security definer |
| [`fa_post_purchase`](fa_post_purchase.sql) | 1 | 0128_financial_assets | security definer |
| [`fa_post_sale`](fa_post_sale.sql) | 1 | 0128_financial_assets | security definer |
| [`fa_schedule`](fa_schedule.sql) | 1 | 0128_financial_assets | security definer |
| [`fa_schedule_calc`](fa_schedule_calc.sql) | 1 | 0128_financial_assets | invoker |
| [`fa_state`](fa_state.sql) | 1 | 0128_financial_assets | security definer |
| [`fa_year_end`](fa_year_end.sql) | 1 | 0128_financial_assets | security definer |
| [`fa_year_end_preview`](fa_year_end_preview.sql) | 1 | 0128_financial_assets | security definer |
| [`fa_years`](fa_years.sql) | 1 | 0128_financial_assets | invoker |
| [`factor_invoices`](factor_invoices.sql) | 1 | 0107_bills_discount_factoring | security definer |
| [`ffe_reserve`](ffe_reserve.sql) | 1 | 0145_ric_replacement_reserve | security definer |
| [`ffe_transfer`](ffe_transfer.sql) | 1 | 0145_ric_replacement_reserve | security definer |
| [`fin4_case_stage`](fin4_case_stage.sql) | 3 | 0166_warehouse_credits | security definer |
| [`fin4_case_start`](fin4_case_start.sql) | 1 | 0137_errors_estimates_related | security definer |
| [`financial_ratios`](financial_ratios.sql) | 2 | 0074_report_simulation | security definer |
| [`financial_statement`](financial_statement.sql) | 4 | 0089_balance_models | invoker |
| [`fiscal_year_company`](fiscal_year_company.sql) | 2 | 0085_permissions_ownership | security definer |
| [`flash_cascade`](flash_cascade.sql) | 1 | 0138_daily_flash | security definer |
| [`flash_case_fill`](flash_case_fill.sql) | 6 | 0147_usali_statement | security definer |
| [`flash_case_plan`](flash_case_plan.sql) | 1 | 0138_daily_flash | invoker |
| [`flash_case_salsas`](flash_case_salsas.sql) | 1 | 0138_daily_flash | security definer |
| [`flash_case_setup`](flash_case_setup.sql) | 1 | 0138_daily_flash | security definer |
| [`flash_cause`](flash_cause.sql) | 1 | 0138_daily_flash | invoker |
| [`flash_construction`](flash_construction.sql) | 1 | 0138_daily_flash | security definer |
| [`flash_default_date`](flash_default_date.sql) | 1 | 0138_daily_flash | security definer |
| [`flash_engine_of`](flash_engine_of.sql) | 1 | 0138_daily_flash | security definer |
| [`flash_factory`](flash_factory.sql) | 1 | 0138_daily_flash | security definer |
| [`flash_factory_plan`](flash_factory_plan.sql) | 1 | 0138_daily_flash | security definer |
| [`flash_frame`](flash_frame.sql) | 1 | 0138_daily_flash | security definer |
| [`flash_hotel`](flash_hotel.sql) | 1 | 0138_daily_flash | security definer |
| [`flash_light`](flash_light.sql) | 1 | 0138_daily_flash | invoker |
| [`flash_margin_forecast`](flash_margin_forecast.sql) | 1 | 0138_daily_flash | security definer |
| [`flash_model_lines`](flash_model_lines.sql) | 2 | 0143_hotel_bookings_daily_close | security definer |
| [`flash_online`](flash_online.sql) | 1 | 0138_daily_flash | security definer |
| [`flash_pace`](flash_pace.sql) | 1 | 0138_daily_flash | invoker |
| [`flash_retail`](flash_retail.sql) | 1 | 0138_daily_flash | security definer |
| [`flash_rows`](flash_rows.sql) | 1 | 0138_daily_flash | security definer |
| [`flash_services`](flash_services.sql) | 1 | 0138_daily_flash | security definer |
| [`flash_settings_of`](flash_settings_of.sql) | 1 | 0138_daily_flash | security definer |
| [`flash_status`](flash_status.sql) | 1 | 0138_daily_flash | security definer |
| [`flash_variance`](flash_variance.sql) | 1 | 0138_daily_flash | invoker |
| [`forecast_accuracy_calc`](forecast_accuracy_calc.sql) | 2 | 0158_operation_date | security definer |
| [`forecast_case_salsas`](forecast_case_salsas.sql) | 3 | 0128_financial_assets | security definer |
| [`forecast_close_case_salsas`](forecast_close_case_salsas.sql) | 1 | 0126_forecast_accuracy | security definer |
| [`forecast_depreciation`](forecast_depreciation.sql) | 1 | 0125_management_forecast | security definer |
| [`forecast_month`](forecast_month.sql) | 2 | 0158_operation_date | security definer |
| [`forecast_month_state`](forecast_month_state.sql) | 1 | 0126_forecast_accuracy | security definer |
| [`forecast_scenario_apply`](forecast_scenario_apply.sql) | 1 | 0126_forecast_accuracy | invoker |
| [`forecast_scenario_params`](forecast_scenario_params.sql) | 1 | 0126_forecast_accuracy | invoker |
| [`forecast_scenarios`](forecast_scenarios.sql) | 1 | 0126_forecast_accuracy | security definer |
| [`forecast_snapshots`](forecast_snapshots.sql) | 2 | 0126_forecast_accuracy | security definer |
| [`forecast_split`](forecast_split.sql) | 1 | 0104_treasury_forecast | security definer |
| [`forecast_to_operations`](forecast_to_operations.sql) | 1 | 0143_hotel_bookings_daily_close | security definer |
| [`forecast_zoom`](forecast_zoom.sql) | 2 | 0158_operation_date | security definer |
| [`form_347`](form_347.sql) | 4 | 0164_withholdings_when_due | invoker |
| [`form_349`](form_349.sql) | 2 | 0163_intra_eu_periods | invoker |
| [`form_349_at`](form_349_at.sql) | 1 | 0163_intra_eu_periods | invoker |
| [`form_349_ops`](form_349_ops.sql) | 1 | 0163_intra_eu_periods | invoker |
| [`form_349_period`](form_349_period.sql) | 2 | 0163_intra_eu_periods | invoker |
| [`form_349_periods`](form_349_periods.sql) | 1 | 0163_intra_eu_periods | invoker |
| [`formulate_accounts`](formulate_accounts.sql) | 1 | 0137_errors_estimates_related | security definer |
| [`formulation_limit`](formulation_limit.sql) | 1 | 0137_errors_estimates_related | security definer |
| [`fs_abridged_line`](fs_abridged_line.sql) | 1 | 0089_balance_models | invoker |
| [`fs_amounts`](fs_amounts.sql) | 2 | 0075_dashboards | invoker |
| [`fs_amounts_at`](fs_amounts_at.sql) | 1 | 0075_dashboards | invoker |
| [`fs_check_model`](fs_check_model.sql) | 1 | 0089_balance_models | invoker |
| [`fs_classified_accounts`](fs_classified_accounts.sql) | 4 | 0075_dashboards | invoker |
| [`fs_classified_at`](fs_classified_at.sql) | 4 | 0108_opening_balance | security definer |
| [`fs_compensated`](fs_compensated.sql) | 1 | 0096_compensated_balance_and_audits | invoker |
| [`fs_compensated_ratios`](fs_compensated_ratios.sql) | 1 | 0096_compensated_balance_and_audits | invoker |
| [`fs_line_accounts`](fs_line_accounts.sql) | 3 | 0089_balance_models | invoker |
| [`fs_line_anomalies`](fs_line_anomalies.sql) | 2 | 0089_balance_models | invoker |
| [`fs_model_amounts`](fs_model_amounts.sql) | 1 | 0089_balance_models | invoker |
| [`fs_model_classified_at`](fs_model_classified_at.sql) | 1 | 0089_balance_models | invoker |
| [`fs_model_line_set`](fs_model_line_set.sql) | 1 | 0089_balance_models | invoker |
| [`fs_multi_year`](fs_multi_year.sql) | 1 | 0109_horizontal_cycle_nof | invoker |
| [`fs_opening`](fs_opening.sql) | 1 | 0108_opening_balance | invoker |
| [`fx_advance_shares`](fx_advance_shares.sql) | 1 | 0167_currency_and_loans | invoker |
| [`fx_book_part`](fx_book_part.sql) | 1 | 0130_foreign_currency | invoker |
| [`fx_case_salsas`](fx_case_salsas.sql) | 2 | 0166_warehouse_credits | security definer |
| [`fx_credit_difference`](fx_credit_difference.sql) | 1 | 0167_currency_and_loans | security definer |
| [`fx_credit_redo`](fx_credit_redo.sql) | 1 | 0167_currency_and_loans | security definer |
| [`fx_difference`](fx_difference.sql) | 1 | 0130_foreign_currency | invoker |
| [`fx_invoice_payload`](fx_invoice_payload.sql) | 2 | 0167_currency_and_loans | invoker |
| [`fx_open_items`](fx_open_items.sql) | 2 | 0167_currency_and_loans | invoker |
| [`fx_text`](fx_text.sql) | 1 | 0167_currency_and_loans | invoker |
| [`fx_to_eur`](fx_to_eur.sql) | 1 | 0130_foreign_currency | invoker |
| [`fx_year_end`](fx_year_end.sql) | 2 | 0167_currency_and_loans | security definer |
| [`fx_year_end_items`](fx_year_end_items.sql) | 1 | 0167_currency_and_loans | invoker |
| [`fx_year_end_preview`](fx_year_end_preview.sql) | 2 | 0167_currency_and_loans | invoker |
| [`fx_year_end_undo`](fx_year_end_undo.sql) | 2 | 0167_currency_and_loans | security definer |
| [`gateway_fee`](gateway_fee.sql) | 1 | 0133_online_store_case | invoker |
| [`general_ledger`](general_ledger.sql) | 3 | 0077_large_companies | security definer |
| [`generate_practice_statement`](generate_practice_statement.sql) | 2 | 0140_delete_with_condition | security definer |
| [`global_impairment_calc`](global_impairment_calc.sql) | 1 | 0043_year_end_adjustments | invoker |
| [`goods_family`](goods_family.sql) | 1 | 0131_retail_case | security definer |
| [`goods_last_count`](goods_last_count.sql) | 1 | 0131_retail_case | security definer |
| [`goods_margin`](goods_margin.sql) | 1 | 0131_retail_case | security definer |
| [`goods_theoretical_cost`](goods_theoretical_cost.sql) | 1 | 0131_retail_case | invoker |
| [`goods_unknown_shrink`](goods_unknown_shrink.sql) | 1 | 0131_retail_case | invoker |
| [`grade_exercise`](grade_exercise.sql) | 2 | 0056_grader_fixes | invoker |
| [`grant_cancel`](grant_cancel.sql) | 1 | 0064_grants | security definer |
| [`grant_check`](grant_check.sql) | 1 | 0064_grants | security definer |
| [`grant_collect`](grant_collect.sql) | 1 | 0064_grants | security definer |
| [`grant_company_access`](grant_company_access.sql) | 2 | 0085_permissions_ownership | security definer |
| [`grant_create`](grant_create.sql) | 2 | 0159_advances_numbering | security definer |
| [`grant_imputation_amount`](grant_imputation_amount.sql) | 1 | 0064_grants | security definer |
| [`grant_impute_rest`](grant_impute_rest.sql) | 1 | 0064_grants | security definer |
| [`grant_position`](grant_position.sql) | 1 | 0064_grants | security definer |
| [`grant_status`](grant_status.sql) | 1 | 0064_grants | security definer |
| [`grant_unconditional`](grant_unconditional.sql) | 1 | 0064_grants | security definer |
| [`grant_year_end`](grant_year_end.sql) | 1 | 0064_grants | security definer |
| [`grant_year_end_preview`](grant_year_end_preview.sql) | 1 | 0064_grants | security definer |
| [`home_kpis`](home_kpis.sql) | 2 | 0078_company_isolation | security definer |
| [`hotel_case_blocks`](hotel_case_blocks.sql) | 1 | 0132_hotel_case | security definer |
| [`hotel_case_bookings`](hotel_case_bookings.sql) | 2 | 0144_hotel_allotments_virtual_card | security definer |
| [`hotel_case_cardon`](hotel_case_cardon.sql) | 2 | 0144_hotel_allotments_virtual_card | security definer |
| [`hotel_case_data`](hotel_case_data.sql) | 1 | 0132_hotel_case | invoker |
| [`hotel_case_month`](hotel_case_month.sql) | 4 | 0167_currency_and_loans | security definer |
| [`hotel_case_nights`](hotel_case_nights.sql) | 1 | 0132_hotel_case | invoker |
| [`hotel_front_case`](hotel_front_case.sql) | 1 | 0143_hotel_bookings_daily_close | security definer |
| [`hotel_front_state`](hotel_front_state.sql) | 2 | 0145_ric_replacement_reserve | security definer |
| [`hotel_kpis`](hotel_kpis.sql) | 4 | 0144_hotel_allotments_virtual_card | security definer |
| [`hotel_month_nights`](hotel_month_nights.sql) | 1 | 0132_hotel_case | invoker |
| [`hotel_payroll_case`](hotel_payroll_case.sql) | 1 | 0146_seasonal_payroll | security definer |
| [`hotel_payroll_people`](hotel_payroll_people.sql) | 1 | 0146_seasonal_payroll | invoker |
| [`hotel_payroll_state`](hotel_payroll_state.sql) | 1 | 0146_seasonal_payroll | security definer |
| [`hotel_prepaid_case`](hotel_prepaid_case.sql) | 2 | 0161_tax_year_end | security definer |
| [`hotel_prepaid_state`](hotel_prepaid_state.sql) | 2 | 0145_ric_replacement_reserve | security definer |
| [`hotel_ric_case`](hotel_ric_case.sql) | 1 | 0145_ric_replacement_reserve | security definer |
| [`hotel_ric_state`](hotel_ric_state.sql) | 1 | 0145_ric_replacement_reserve | security definer |
| [`hour_cost`](hour_cost.sql) | 1 | 0135_advisory_case | invoker |
| [`hours_bill_split`](hours_bill_split.sql) | 1 | 0135_advisory_case | invoker |
| [`impair_asset`](impair_asset.sql) | 1 | 0046_asset_impairment | security definer |
| [`impair_receivable`](impair_receivable.sql) | 2 | 0159_advances_numbering | security definer |
| [`impair_receivables_global`](impair_receivables_global.sql) | 2 | 0159_advances_numbering | security definer |
| [`import_account_name`](import_account_name.sql) | 1 | 0021_journal_import | invoker |
| [`import_batch_open`](import_batch_open.sql) | 1 | 0021_journal_import | invoker |
| [`import_credit`](import_credit.sql) | 1 | 0021_journal_import | invoker |
| [`import_debit`](import_debit.sql) | 1 | 0021_journal_import | invoker |
| [`import_finish`](import_finish.sql) | 1 | 0021_journal_import | security definer |
| [`import_post_month`](import_post_month.sql) | 1 | 0021_journal_import | security definer |
| [`import_posting_accounts`](import_posting_accounts.sql) | 1 | 0008_import_accounts | invoker |
| [`import_prepare`](import_prepare.sql) | 1 | 0021_journal_import | security definer |
| [`import_preview`](import_preview.sql) | 1 | 0021_journal_import | security definer |
| [`import_start`](import_start.sql) | 3 | 0085_permissions_ownership | invoker |
| [`integrity_checks`](integrity_checks.sql) | 6 | 0163_intra_eu_periods | invoker |
| [`intra_eu_lines`](intra_eu_lines.sql) | 2 | 0163_intra_eu_periods | invoker |
| [`inventory_account`](inventory_account.sql) | 1 | 0047_inventory_closing | security definer |
| [`inventory_method_change`](inventory_method_change.sql) | 1 | 0137_errors_estimates_related | security definer |
| [`inventory_method_preview`](inventory_method_preview.sql) | 1 | 0137_errors_estimates_related | security definer |
| [`inventory_preview`](inventory_preview.sql) | 1 | 0047_inventory_closing | invoker |
| [`invoice_advance_for`](invoice_advance_for.sql) | 1 | 0163_intra_eu_periods | invoker |
| [`invoice_credit_state`](invoice_credit_state.sql) | 2 | 0167_currency_and_loans | invoker |
| [`invoice_date_notices`](invoice_date_notices.sql) | 2 | 0159_advances_numbering | invoker |
| [`invoice_entry_lines`](invoice_entry_lines.sql) | 18 | 0165_assets_by_invoice_line | invoker |
| [`invoice_fx_history`](invoice_fx_history.sql) | 2 | 0167_currency_and_loans | invoker |
| [`invoice_is_advance`](invoice_is_advance.sql) | 1 | 0103_treasury_accounts_transfers_advances | invoker |
| [`invoice_pending`](invoice_pending.sql) | 2 | 0135_advisory_case | invoker |
| [`invoice_product_check`](invoice_product_check.sql) | 1 | 0125_management_forecast | invoker |
| [`irpf_active_months`](irpf_active_months.sql) | 1 | 0117_payroll_irpf | invoker |
| [`irpf_calc`](irpf_calc.sql) | 1 | 0117_payroll_irpf | security definer |
| [`irpf_compute`](irpf_compute.sql) | 4 | 0146_seasonal_payroll | invoker |
| [`irpf_general_pct`](irpf_general_pct.sql) | 1 | 0117_payroll_irpf | invoker |
| [`irpf_months`](irpf_months.sql) | 1 | 0146_seasonal_payroll | invoker |
| [`irpf_opening_calc`](irpf_opening_calc.sql) | 2 | 0139_workforce_capacity | invoker |
| [`irpf_opening_suggest`](irpf_opening_suggest.sql) | 1 | 0117_payroll_irpf | security definer |
| [`irpf_quota`](irpf_quota.sql) | 2 | 0118_payroll_termination | invoker |
| [`irpf_scale`](irpf_scale.sql) | 1 | 0117_payroll_irpf | invoker |
| [`is_admin`](is_admin.sql) | 3 | 0015_guest_access | invoker |
| [`is_anonymous`](is_anonymous.sql) | 1 | 0015_guest_access | invoker |
| [`is_data_owner`](is_data_owner.sql) | 1 | 0027_members | security definer |
| [`is_owner`](is_owner.sql) | 1 | 0007_demo_and_limits | security definer |
| [`is_settlement_entry`](is_settlement_entry.sql) | 2 | 0017_year_closing | invoker |
| [`is_trusted`](is_trusted.sql) | 1 | 0072_temporary_companies | security definer |
| [`is_year_closing_entry`](is_year_closing_entry.sql) | 1 | 0017_year_closing | invoker |
| [`labour_variance`](labour_variance.sql) | 1 | 0119_labour_variance | security definer |
| [`lease_classify`](lease_classify.sql) | 1 | 0129_fixed_assets_leasing | invoker |
| [`legal_form_from_tax_id`](legal_form_from_tax_id.sql) | 1 | 0033_withholding_rules | invoker |
| [`link_payment`](link_payment.sql) | 3 | 0160_refunds_and_locks | security definer |
| [`load_case`](load_case.sql) | 10 | 0137_errors_estimates_related | invoker |
| [`loan_account`](loan_account.sql) | 1 | 0062_loans | security definer |
| [`loan_accrual_rows`](loan_accrual_rows.sql) | 1 | 0167_currency_and_loans | security definer |
| [`loan_calc`](loan_calc.sql) | 3 | 0167_currency_and_loans | invoker |
| [`loan_cancel`](loan_cancel.sql) | 3 | 0165_assets_by_invoice_line | security definer |
| [`loan_check`](loan_check.sql) | 1 | 0062_loans | security definer |
| [`loan_create`](loan_create.sql) | 4 | 0159_advances_numbering | security definer |
| [`loan_days360`](loan_days360.sql) | 1 | 0062_loans | invoker |
| [`loan_effective_rate`](loan_effective_rate.sql) | 2 | 0167_currency_and_loans | invoker |
| [`loan_french_payments`](loan_french_payments.sql) | 1 | 0062_loans | invoker |
| [`loan_instalment_invoice`](loan_instalment_invoice.sql) | 3 | 0167_currency_and_loans | security definer |
| [`loan_next_instalment`](loan_next_instalment.sql) | 1 | 0062_loans | security definer |
| [`loan_payment`](loan_payment.sql) | 2 | 0167_currency_and_loans | security definer |
| [`loan_position`](loan_position.sql) | 2 | 0167_currency_and_loans | security definer |
| [`loan_present_value`](loan_present_value.sql) | 1 | 0062_loans | invoker |
| [`loan_prior_year_guard`](loan_prior_year_guard.sql) | 1 | 0167_currency_and_loans | security definer |
| [`loan_rows`](loan_rows.sql) | 1 | 0062_loans | invoker |
| [`loan_short_target`](loan_short_target.sql) | 2 | 0167_currency_and_loans | security definer |
| [`loan_status`](loan_status.sql) | 2 | 0129_fixed_assets_leasing | security definer |
| [`loan_year_end`](loan_year_end.sql) | 2 | 0167_currency_and_loans | security definer |
| [`loan_year_end_preview`](loan_year_end_preview.sql) | 2 | 0167_currency_and_loans | security definer |
| [`management_close`](management_close.sql) | 2 | 0158_operation_date | security definer |
| [`match_lines`](match_lines.sql) | 1 | 0105_bank_reconciliation | security definer |
| [`measure_forecast`](measure_forecast.sql) | 1 | 0126_forecast_accuracy | security definer |
| [`memory_data`](memory_data.sql) | 4 | 0160_refunds_and_locks | security definer |
| [`memory_moves`](memory_moves.sql) | 1 | 0110_annual_report_notes | security definer |
| [`month_close_preview`](month_close_preview.sql) | 3 | 0146_seasonal_payroll | security definer |
| [`month_share`](month_share.sql) | 1 | 0146_seasonal_payroll | invoker |
| [`monthly_settlement`](monthly_settlement.sql) | 1 | 0144_hotel_allotments_virtual_card | security definer |
| [`monthly_settlement_preview`](monthly_settlement_preview.sql) | 1 | 0144_hotel_allotments_virtual_card | security definer |
| [`my_profile`](my_profile.sql) | 3 | 0072_temporary_companies | security definer |
| [`my_role`](my_role.sql) | 1 | 0006_security_rls | security definer |
| [`net_turnover`](net_turnover.sql) | 1 | 0057_corporate_tax | invoker |
| [`next_subaccount_no`](next_subaccount_no.sql) | 1 | 0025_entry_tutor | invoker |
| [`nondeductible_rows`](nondeductible_rows.sql) | 1 | 0165_assets_by_invoice_line | invoker |
| [`nondeductible_split`](nondeductible_split.sql) | 1 | 0162_pro_rata_cost | invoker |
| [`normalize_tax_id`](normalize_tax_id.sql) | 1 | 0009_partners | invoker |
| [`on_the_books`](on_the_books.sql) | 2 | 0144_hotel_allotments_virtual_card | security definer |
| [`onerous_prefix`](onerous_prefix.sql) | 1 | 0134_construction_case | invoker |
| [`online_case_data`](online_case_data.sql) | 1 | 0133_online_store_case | invoker |
| [`online_case_malpais`](online_case_malpais.sql) | 1 | 0133_online_store_case | security definer |
| [`online_case_month`](online_case_month.sql) | 1 | 0133_online_store_case | security definer |
| [`online_case_orders`](online_case_orders.sql) | 1 | 0133_online_store_case | invoker |
| [`online_kpis`](online_kpis.sql) | 1 | 0133_online_store_case | security definer |
| [`open_bill`](open_bill.sql) | 1 | 0106_bills_portfolio | security definer |
| [`open_items`](open_items.sql) | 6 | 0160_refunds_and_locks | invoker |
| [`open_month_of`](open_month_of.sql) | 1 | 0135_advisory_case | security definer |
| [`open_statement`](open_statement.sql) | 1 | 0105_bank_reconciliation | security definer |
| [`open_year_of`](open_year_of.sql) | 1 | 0132_hotel_case | security definer |
| [`opening_only`](opening_only.sql) | 1 | 0108_opening_balance | invoker |
| [`operation_for_lines`](operation_for_lines.sql) | 1 | 0054_operations_exercises | invoker |
| [`operation_invoice_payload`](operation_invoice_payload.sql) | 1 | 0158_operation_date | invoker |
| [`order_activity_months`](order_activity_months.sql) | 1 | 0121_job_order_costing | security definer |
| [`order_case_tabaiba`](order_case_tabaiba.sql) | 2 | 0122_activity_based_costing | security definer |
| [`order_check_move`](order_check_move.sql) | 1 | 0121_job_order_costing | security definer |
| [`order_cost_to`](order_cost_to.sql) | 1 | 0121_job_order_costing | security definer |
| [`order_idle_cost`](order_idle_cost.sql) | 1 | 0121_job_order_costing | invoker |
| [`order_month`](order_month.sql) | 2 | 0166_warehouse_credits | security definer |
| [`order_month_close`](order_month_close.sql) | 1 | 0121_job_order_costing | security definer |
| [`order_month_closed`](order_month_closed.sql) | 1 | 0121_job_order_costing | security definer |
| [`order_month_lines`](order_month_lines.sql) | 1 | 0121_job_order_costing | security definer |
| [`order_month_reopen`](order_month_reopen.sql) | 1 | 0121_job_order_costing | security definer |
| [`order_remainder_small`](order_remainder_small.sql) | 1 | 0121_job_order_costing | invoker |
| [`order_requests_list`](order_requests_list.sql) | 1 | 0142_recipes_accept_order | security definer |
| [`order_sheet`](order_sheet.sql) | 1 | 0121_job_order_costing | security definer |
| [`order_sheet_by_code`](order_sheet_by_code.sql) | 1 | 0121_job_order_costing | security definer |
| [`orders_overview`](orders_overview.sql) | 1 | 0121_job_order_costing | security definer |
| [`outlay_pending`](outlay_pending.sql) | 1 | 0135_advisory_case | invoker |
| [`outlay_register`](outlay_register.sql) | 1 | 0135_advisory_case | security definer |
| [`outlays_list`](outlays_list.sql) | 1 | 0135_advisory_case | security definer |
| [`partner_control_account`](partner_control_account.sql) | 1 | 0009_partners | invoker |
| [`partner_payment_delay`](partner_payment_delay.sql) | 3 | 0160_refunds_and_locks | security definer |
| [`partner_statement`](partner_statement.sql) | 2 | 0160_refunds_and_locks | security definer |
| [`partners_collection`](partners_collection.sql) | 1 | 0144_hotel_allotments_virtual_card | security definer |
| [`pay_payroll`](pay_payroll.sql) | 1 | 0049_payroll | security definer |
| [`payroll_center_cost`](payroll_center_cost.sql) | 1 | 0119_labour_variance | security definer |
| [`payroll_center_split`](payroll_center_split.sql) | 2 | 0118_payroll_termination | security definer |
| [`payroll_preview`](payroll_preview.sql) | 2 | 0146_seasonal_payroll | security definer |
| [`payroll_rates_year`](payroll_rates_year.sql) | 1 | 0139_workforce_capacity | security definer |
| [`payslip_calc`](payslip_calc.sql) | 3 | 0117_payroll_irpf | invoker |
| [`payslip_core`](payslip_core.sql) | 3 | 0146_seasonal_payroll | invoker |
| [`pct_text`](pct_text.sql) | 1 | 0051_tax_forms | invoker |
| [`pending_advances`](pending_advances.sql) | 2 | 0167_currency_and_loans | invoker |
| [`personnel_drilldown`](personnel_drilldown.sql) | 2 | 0118_payroll_termination | security definer |
| [`pgc_account_problem`](pgc_account_problem.sql) | 1 | 0056_grader_fixes | invoker |
| [`plan_nights`](plan_nights.sql) | 1 | 0143_hotel_bookings_daily_close | security definer |
| [`post_bank_line`](post_bank_line.sql) | 2 | 0107_bills_discount_factoring | security definer |
| [`post_cash_transfer`](post_cash_transfer.sql) | 1 | 0103_treasury_accounts_transfers_advances | security definer |
| [`post_closing_entry`](post_closing_entry.sql) | 1 | 0017_year_closing | invoker |
| [`post_daily_sales`](post_daily_sales.sql) | 3 | 0140_delete_with_condition | security definer |
| [`post_depreciation`](post_depreciation.sql) | 2 | 0046_asset_impairment | security definer |
| [`post_entries`](post_entries.sql) | 1 | 0070_entries_screen | security definer |
| [`post_entry`](post_entry.sql) | 2 | 0166_warehouse_credits | invoker |
| [`post_goods_count`](post_goods_count.sql) | 1 | 0131_retail_case | security definer |
| [`post_internal_consumption`](post_internal_consumption.sql) | 1 | 0132_hotel_case | security definer |
| [`post_inventory`](post_inventory.sql) | 3 | 0166_warehouse_credits | security definer |
| [`post_invoice`](post_invoice.sql) | 21 | 0167_currency_and_loans | invoker |
| [`post_order_hours`](post_order_hours.sql) | 1 | 0121_job_order_costing | security definer |
| [`post_outlay`](post_outlay.sql) | 1 | 0135_advisory_case | security definer |
| [`post_payment`](post_payment.sql) | 4 | 0141_shorter_case_loads | security definer |
| [`post_payment_fx`](post_payment_fx.sql) | 3 | 0167_currency_and_loans | security definer |
| [`post_pro_rata_regularization`](post_pro_rata_regularization.sql) | 2 | 0162_pro_rata_cost | invoker |
| [`post_refund`](post_refund.sql) | 2 | 0167_currency_and_loans | security definer |
| [`post_refund_fx`](post_refund_fx.sql) | 1 | 0167_currency_and_loans | security definer |
| [`post_return`](post_return.sql) | 2 | 0159_advances_numbering | security definer |
| [`post_settlement`](post_settlement.sql) | 1 | 0133_online_store_case | security definer |
| [`post_tax_settlement`](post_tax_settlement.sql) | 3 | 0162_pro_rata_cost | invoker |
| [`post_termination`](post_termination.sql) | 2 | 0119_labour_variance | security definer |
| [`pre_tax_result`](pre_tax_result.sql) | 1 | 0057_corporate_tax | invoker |
| [`prepaid_compare`](prepaid_compare.sql) | 1 | 0144_hotel_allotments_virtual_card | invoker |
| [`preview_invoice`](preview_invoice.sql) | 4 | 0158_operation_date | invoker |
| [`prior_adjust_core`](prior_adjust_core.sql) | 2 | 0159_advances_numbering | security definer |
| [`prior_adjust_json`](prior_adjust_json.sql) | 1 | 0137_errors_estimates_related | security definer |
| [`prior_period_adjustment`](prior_period_adjustment.sql) | 1 | 0137_errors_estimates_related | security definer |
| [`prior_period_release`](prior_period_release.sql) | 1 | 0137_errors_estimates_related | security definer |
| [`prior_tax_effect`](prior_tax_effect.sql) | 1 | 0137_errors_estimates_related | invoker |
| [`pro_rata_calc`](pro_rata_calc.sql) | 4 | 0163_intra_eu_periods | invoker |
| [`production_reports_check`](production_reports_check.sql) | 1 | 0138_daily_flash | security definer |
| [`production_reports_month`](production_reports_month.sql) | 1 | 0138_daily_flash | security definer |
| [`productivity_bonus`](productivity_bonus.sql) | 1 | 0139_workforce_capacity | security definer |
| [`proposed_tax_code`](proposed_tax_code.sql) | 1 | 0144_hotel_allotments_virtual_card | security definer |
| [`provision_account`](provision_account.sql) | 2 | 0156_solid_base | security definer |
| [`provision_add_movement`](provision_add_movement.sql) | 1 | 0045_provisions | security definer |
| [`provision_balance`](provision_balance.sql) | 1 | 0045_provisions | invoker |
| [`provision_excess_account`](provision_excess_account.sql) | 1 | 0156_solid_base | security definer |
| [`provision_post`](provision_post.sql) | 1 | 0045_provisions | security definer |
| [`provision_prefix`](provision_prefix.sql) | 2 | 0156_solid_base | invoker |
| [`provision_subaccount`](provision_subaccount.sql) | 2 | 0157_pgc_cards | security definer |
| [`purge_company_step`](purge_company_step.sql) | 9 | 0152_delete_company_time_limit | security definer |
| [`quality_card`](quality_card.sql) | 1 | 0084_quality_dashboard | invoker |
| [`quality_checks`](quality_checks.sql) | 1 | 0084_quality_dashboard | invoker |
| [`quarter_end`](quarter_end.sql) | 1 | 0012_tax_settlement | invoker |
| [`quarter_start`](quarter_start.sql) | 1 | 0012_tax_settlement | invoker |
| [`quarter_tax_deadline`](quarter_tax_deadline.sql) | 1 | 0104_treasury_forecast | invoker |
| [`rate_at`](rate_at.sql) | 1 | 0135_advisory_case | security definer |
| [`ratio_parts`](ratio_parts.sql) | 2 | 0024_ai_context | security definer |
| [`realization`](realization.sql) | 1 | 0135_advisory_case | invoker |
| [`recipe_case_cardon`](recipe_case_cardon.sql) | 1 | 0142_recipes_accept_order | security definer |
| [`recipe_cost`](recipe_cost.sql) | 1 | 0142_recipes_accept_order | security definer |
| [`recipe_line_cost`](recipe_line_cost.sql) | 1 | 0142_recipes_accept_order | invoker |
| [`recipe_line_variance`](recipe_line_variance.sql) | 1 | 0142_recipes_accept_order | invoker |
| [`recipe_units`](recipe_units.sql) | 1 | 0142_recipes_accept_order | security definer |
| [`recipe_variance`](recipe_variance.sql) | 1 | 0142_recipes_accept_order | security definer |
| [`recipes_month`](recipes_month.sql) | 1 | 0142_recipes_accept_order | security definer |
| [`reclassify_provision`](reclassify_provision.sql) | 1 | 0045_provisions | security definer |
| [`reconciliation_report`](reconciliation_report.sql) | 1 | 0105_bank_reconciliation | security definer |
| [`record_shrinkage`](record_shrinkage.sql) | 1 | 0131_retail_case | security definer |
| [`recover_bill`](recover_bill.sql) | 2 | 0127_closing_cleanup | security definer |
| [`recurring_due`](recurring_due.sql) | 1 | 0135_advisory_case | security definer |
| [`recurring_issue`](recurring_issue.sql) | 1 | 0144_hotel_allotments_virtual_card | security definer |
| [`recurring_month`](recurring_month.sql) | 1 | 0135_advisory_case | security definer |
| [`register_subsequent_event`](register_subsequent_event.sql) | 1 | 0137_errors_estimates_related | security definer |
| [`related_account`](related_account.sql) | 1 | 0137_errors_estimates_related | security definer |
| [`related_invoice_payload`](related_invoice_payload.sql) | 1 | 0137_errors_estimates_related | invoker |
| [`related_party_summary`](related_party_summary.sql) | 1 | 0137_errors_estimates_related | security definer |
| [`related_register`](related_register.sql) | 1 | 0137_errors_estimates_related | security definer |
| [`release_retention`](release_retention.sql) | 1 | 0134_construction_case | security definer |
| [`remit_bills`](remit_bills.sql) | 1 | 0106_bills_portfolio | security definer |
| [`reopen_cost_month`](reopen_cost_month.sql) | 2 | 0112_process_costing_wip | security definer |
| [`reopen_fiscal_year`](reopen_fiscal_year.sql) | 2 | 0137_errors_estimates_related | invoker |
| [`reopen_month`](reopen_month.sql) | 1 | 0069_monthly_accounting | security definer |
| [`reopen_reconciliation`](reopen_reconciliation.sql) | 1 | 0105_bank_reconciliation | security definer |
| [`report_drafts`](report_drafts.sql) | 1 | 0074_report_simulation | invoker |
| [`restatements_overview`](restatements_overview.sql) | 1 | 0137_errors_estimates_related | security definer |
| [`result_account_no`](result_account_no.sql) | 1 | 0017_year_closing | invoker |
| [`result_breakdown`](result_breakdown.sql) | 1 | 0163_intra_eu_periods | invoker |
| [`retail_account`](retail_account.sql) | 1 | 0131_retail_case | security definer |
| [`retail_case_data`](retail_case_data.sql) | 1 | 0131_retail_case | invoker |
| [`retail_case_mark`](retail_case_mark.sql) | 1 | 0131_retail_case | security definer |
| [`retail_case_month`](retail_case_month.sql) | 1 | 0131_retail_case | security definer |
| [`retail_case_tajinaste`](retail_case_tajinaste.sql) | 1 | 0131_retail_case | security definer |
| [`retention_account`](retention_account.sql) | 1 | 0134_construction_case | security definer |
| [`retention_register`](retention_register.sql) | 1 | 0134_construction_case | security definer |
| [`retentions_list`](retentions_list.sql) | 1 | 0134_construction_case | security definer |
| [`retentions_reclass`](retentions_reclass.sql) | 1 | 0134_construction_case | security definer |
| [`return_adjustment`](return_adjustment.sql) | 1 | 0133_online_store_case | invoker |
| [`return_figures`](return_figures.sql) | 1 | 0133_online_store_case | security definer |
| [`return_goods_cost`](return_goods_cost.sql) | 1 | 0133_online_store_case | invoker |
| [`return_policy_at`](return_policy_at.sql) | 1 | 0133_online_store_case | security definer |
| [`returns_month`](returns_month.sql) | 1 | 0133_online_store_case | security definer |
| [`returns_month_end`](returns_month_end.sql) | 1 | 0133_online_store_case | security definer |
| [`reverse_accrual`](reverse_accrual.sql) | 1 | 0043_year_end_adjustments | security definer |
| [`reverse_accruals`](reverse_accruals.sql) | 1 | 0043_year_end_adjustments | security definer |
| [`reverse_asset_impairment`](reverse_asset_impairment.sql) | 3 | 0165_assets_by_invoice_line | security definer |
| [`reverse_cards`](reverse_cards.sql) | 1 | 0096_compensated_balance_and_audits | invoker |
| [`reverse_entry`](reverse_entry.sql) | 3 | 0017_year_closing | invoker |
| [`reverse_impairment`](reverse_impairment.sql) | 1 | 0043_year_end_adjustments | security definer |
| [`revise_provision`](revise_provision.sql) | 1 | 0045_provisions | security definer |
| [`revoke_company_access`](revoke_company_access.sql) | 2 | 0085_permissions_ownership | security definer |
| [`ric_allocate`](ric_allocate.sql) | 1 | 0145_ric_replacement_reserve | security definer |
| [`ric_cancel`](ric_cancel.sql) | 1 | 0145_ric_replacement_reserve | security definer |
| [`ric_distribute`](ric_distribute.sql) | 1 | 0145_ric_replacement_reserve | security definer |
| [`ric_distribution_of`](ric_distribution_of.sql) | 1 | 0145_ric_replacement_reserve | security definer |
| [`ric_figures`](ric_figures.sql) | 1 | 0145_ric_replacement_reserve | invoker |
| [`ric_limit`](ric_limit.sql) | 1 | 0145_ric_replacement_reserve | security definer |
| [`ric_regularize`](ric_regularize.sql) | 1 | 0145_ric_replacement_reserve | security definer |
| [`ric_status`](ric_status.sql) | 2 | 0149_ric_breach_year_rate | security definer |
| [`run_audit_checks`](run_audit_checks.sql) | 28 | 0167_currency_and_loans | security definer |
| [`run_payroll`](run_payroll.sql) | 5 | 0146_seasonal_payroll | security definer |
| [`run_recurring`](run_recurring.sql) | 2 | 0144_hotel_allotments_virtual_card | security definer |
| [`sale_line_left`](sale_line_left.sql) | 1 | 0165_assets_by_invoice_line | invoker |
| [`save_abc_activities`](save_abc_activities.sql) | 1 | 0122_activity_based_costing | security definer |
| [`save_abc_usage`](save_abc_usage.sql) | 1 | 0122_activity_based_costing | security definer |
| [`save_agreement`](save_agreement.sql) | 3 | 0146_seasonal_payroll | security definer |
| [`save_allotment_contract`](save_allotment_contract.sql) | 2 | 0159_advances_numbering | security definer |
| [`save_availability`](save_availability.sql) | 1 | 0139_workforce_capacity | security definer |
| [`save_booking_curve`](save_booking_curve.sql) | 1 | 0143_hotel_bookings_daily_close | security definer |
| [`save_budget`](save_budget.sql) | 1 | 0115_budget | security definer |
| [`save_budget_cash_opening`](save_budget_cash_opening.sql) | 1 | 0124_master_budget | security definer |
| [`save_budget_cash_rules`](save_budget_cash_rules.sql) | 2 | 0125_management_forecast | security definer |
| [`save_budget_model`](save_budget_model.sql) | 2 | 0138_daily_flash | security definer |
| [`save_bundle`](save_bundle.sql) | 1 | 0132_hotel_case | security definer |
| [`save_business_facts`](save_business_facts.sql) | 5 | 0135_advisory_case | security definer |
| [`save_calendar_day`](save_calendar_day.sql) | 1 | 0138_daily_flash | security definer |
| [`save_capacity_settings`](save_capacity_settings.sql) | 1 | 0139_workforce_capacity | security definer |
| [`save_cash_account`](save_cash_account.sql) | 1 | 0103_treasury_accounts_transfers_advances | security definer |
| [`save_contract`](save_contract.sql) | 2 | 0135_advisory_case | security definer |
| [`save_cost_month`](save_cost_month.sql) | 4 | 0114_contribution_margin | security definer |
| [`save_cost_setup`](save_cost_setup.sql) | 3 | 0113_standard_costing | security definer |
| [`save_cost_standards`](save_cost_standards.sql) | 1 | 0113_standard_costing | security definer |
| [`save_customer_order`](save_customer_order.sql) | 1 | 0125_management_forecast | security definer |
| [`save_daily_close`](save_daily_close.sql) | 1 | 0143_hotel_bookings_daily_close | security definer |
| [`save_department`](save_department.sql) | 2 | 0147_usali_statement | security definer |
| [`save_draft`](save_draft.sql) | 1 | 0070_entries_screen | security definer |
| [`save_employee`](save_employee.sql) | 4 | 0159_advances_numbering | security definer |
| [`save_expense_behaviour`](save_expense_behaviour.sql) | 2 | 0115_budget | security definer |
| [`save_ffe_rule`](save_ffe_rule.sql) | 1 | 0145_ric_replacement_reserve | security definer |
| [`save_fixed_contract`](save_fixed_contract.sql) | 1 | 0125_management_forecast | security definer |
| [`save_flash_settings`](save_flash_settings.sql) | 1 | 0138_daily_flash | security definer |
| [`save_forecast`](save_forecast.sql) | 2 | 0126_forecast_accuracy | security definer |
| [`save_forecast_item`](save_forecast_item.sql) | 1 | 0104_treasury_forecast | security definer |
| [`save_goods_family`](save_goods_family.sql) | 2 | 0132_hotel_case | security definer |
| [`save_housekeeping_hours`](save_housekeeping_hours.sql) | 1 | 0142_recipes_accept_order | security definer |
| [`save_in_kind_meals`](save_in_kind_meals.sql) | 1 | 0146_seasonal_payroll | security definer |
| [`save_intermediary`](save_intermediary.sql) | 1 | 0133_online_store_case | security definer |
| [`save_irpf_opening`](save_irpf_opening.sql) | 1 | 0117_payroll_irpf | security definer |
| [`save_material`](save_material.sql) | 1 | 0120_stock_kardex | security definer |
| [`save_memory_note`](save_memory_note.sql) | 1 | 0110_annual_report_notes | security definer |
| [`save_operation_forecast`](save_operation_forecast.sql) | 1 | 0143_hotel_bookings_daily_close | security definer |
| [`save_order_month_costs`](save_order_month_costs.sql) | 1 | 0121_job_order_costing | security definer |
| [`save_order_request`](save_order_request.sql) | 1 | 0142_recipes_accept_order | security definer |
| [`save_overhead_rate`](save_overhead_rate.sql) | 1 | 0121_job_order_costing | security definer |
| [`save_payroll_header`](save_payroll_header.sql) | 1 | 0117_payroll_irpf | security definer |
| [`save_payroll_hours`](save_payroll_hours.sql) | 2 | 0118_payroll_termination | security definer |
| [`save_production_report`](save_production_report.sql) | 1 | 0138_daily_flash | security definer |
| [`save_productivity_norm`](save_productivity_norm.sql) | 1 | 0139_workforce_capacity | security definer |
| [`save_rate_card`](save_rate_card.sql) | 1 | 0135_advisory_case | security definer |
| [`save_recipe`](save_recipe.sql) | 1 | 0142_recipes_accept_order | security definer |
| [`save_recipe_usage`](save_recipe_usage.sql) | 1 | 0142_recipes_accept_order | security definer |
| [`save_recurring`](save_recurring.sql) | 1 | 0135_advisory_case | security definer |
| [`save_related_party`](save_related_party.sql) | 1 | 0137_errors_estimates_related | security definer |
| [`save_return_policy`](save_return_policy.sql) | 1 | 0133_online_store_case | security definer |
| [`save_ric_investment`](save_ric_investment.sql) | 1 | 0145_ric_replacement_reserve | security definer |
| [`save_service_job`](save_service_job.sql) | 1 | 0135_advisory_case | security definer |
| [`save_service_staff`](save_service_staff.sql) | 1 | 0135_advisory_case | security definer |
| [`save_statement`](save_statement.sql) | 1 | 0105_bank_reconciliation | security definer |
| [`save_stay`](save_stay.sql) | 5 | 0159_advances_numbering | security definer |
| [`save_stay_policy`](save_stay_policy.sql) | 1 | 0143_hotel_bookings_daily_close | security definer |
| [`save_stock_settings`](save_stock_settings.sql) | 2 | 0166_warehouse_credits | security definer |
| [`save_timesheet`](save_timesheet.sql) | 1 | 0135_advisory_case | security definer |
| [`save_usali_account`](save_usali_account.sql) | 1 | 0147_usali_statement | security definer |
| [`save_usali_budget`](save_usali_budget.sql) | 1 | 0147_usali_statement | security definer |
| [`save_work_order`](save_work_order.sql) | 1 | 0121_job_order_costing | security definer |
| [`save_workforce_person`](save_workforce_person.sql) | 2 | 0146_seasonal_payroll | security definer |
| [`seasonal_screen`](seasonal_screen.sql) | 1 | 0146_seasonal_payroll | security definer |
| [`sector_kpis`](sector_kpis.sql) | 5 | 0135_advisory_case | security definer |
| [`seniority`](seniority.sql) | 1 | 0146_seasonal_payroll | security definer |
| [`seq_no`](seq_no.sql) | 1 | 0159_advances_numbering | invoker |
| [`service_profitability`](service_profitability.sql) | 1 | 0135_advisory_case | security definer |
| [`service_share`](service_share.sql) | 1 | 0164_withholdings_when_due | invoker |
| [`set_budget_status`](set_budget_status.sql) | 2 | 0124_master_budget | security definer |
| [`set_company_demo`](set_company_demo.sql) | 3 | 0086_synthetic_companies | security definer |
| [`set_control_mode`](set_control_mode.sql) | 1 | 0036_controlled_accounts | security definer |
| [`set_entry_opening`](set_entry_opening.sql) | 1 | 0108_opening_balance | security definer |
| [`set_legal_form`](set_legal_form.sql) | 1 | 0060_equity_operations | security definer |
| [`set_order_status`](set_order_status.sql) | 1 | 0121_job_order_costing | security definer |
| [`set_pro_rata`](set_pro_rata.sql) | 2 | 0162_pro_rata_cost | invoker |
| [`set_vat_regime`](set_vat_regime.sql) | 1 | 0019_reverse_charge_surcharge | invoker |
| [`settle_bill`](settle_bill.sql) | 2 | 0107_bills_discount_factoring | security definer |
| [`settlements_month`](settlements_month.sql) | 1 | 0133_online_store_case | security definer |
| [`setup_hotel_departments`](setup_hotel_departments.sql) | 2 | 0147_usali_statement | security definer |
| [`setup_taxes`](setup_taxes.sql) | 2 | 0134_construction_case | invoker |
| [`setup_withholdings`](setup_withholdings.sql) | 1 | 0018_withholding_exempt | invoker |
| [`simulating`](simulating.sql) | 1 | 0074_report_simulation | invoker |
| [`special_tax_account`](special_tax_account.sql) | 1 | 0019_reverse_charge_surcharge | invoker |
| [`start_accounting`](start_accounting.sql) | 1 | 0069_monthly_accounting | security definer |
| [`statement_ledger`](statement_ledger.sql) | 1 | 0105_bank_reconciliation | security definer |
| [`statement_opening`](statement_opening.sql) | 1 | 0105_bank_reconciliation | security definer |
| [`stay_cancel`](stay_cancel.sql) | 2 | 0159_advances_numbering | security definer |
| [`stay_cancel_preview`](stay_cancel_preview.sql) | 1 | 0143_hotel_bookings_daily_close | security definer |
| [`stay_checkout`](stay_checkout.sql) | 3 | 0144_hotel_allotments_virtual_card | security definer |
| [`stay_month_end`](stay_month_end.sql) | 1 | 0132_hotel_case | security definer |
| [`stay_nights`](stay_nights.sql) | 3 | 0144_hotel_allotments_virtual_card | security definer |
| [`stay_nights_in`](stay_nights_in.sql) | 1 | 0132_hotel_case | invoker |
| [`stay_no_show`](stay_no_show.sql) | 1 | 0132_hotel_case | security definer |
| [`stay_policy_of`](stay_policy_of.sql) | 1 | 0143_hotel_bookings_daily_close | security definer |
| [`stock_active`](stock_active.sql) | 1 | 0120_stock_kardex | security definer |
| [`stock_case_salsas_may`](stock_case_salsas_may.sql) | 1 | 0120_stock_kardex | security definer |
| [`stock_check_move`](stock_check_move.sql) | 1 | 0120_stock_kardex | security definer |
| [`stock_close_month`](stock_close_month.sql) | 2 | 0166_warehouse_credits | security definer |
| [`stock_compare_methods`](stock_compare_methods.sql) | 2 | 0166_warehouse_credits | security definer |
| [`stock_count`](stock_count.sql) | 1 | 0120_stock_kardex | security definer |
| [`stock_credit_guard`](stock_credit_guard.sql) | 1 | 0166_warehouse_credits | security definer |
| [`stock_invoice_lines`](stock_invoice_lines.sql) | 3 | 0166_warehouse_credits | security definer |
| [`stock_kardex`](stock_kardex.sql) | 1 | 0120_stock_kardex | security definer |
| [`stock_kardex_balance`](stock_kardex_balance.sql) | 1 | 0166_warehouse_credits | security definer |
| [`stock_line_nondeductible`](stock_line_nondeductible.sql) | 2 | 0162_pro_rata_cost | security definer |
| [`stock_method`](stock_method.sql) | 1 | 0120_stock_kardex | security definer |
| [`stock_month`](stock_month.sql) | 2 | 0166_warehouse_credits | security definer |
| [`stock_move_json`](stock_move_json.sql) | 2 | 0166_warehouse_credits | security definer |
| [`stock_open_months`](stock_open_months.sql) | 1 | 0166_warehouse_credits | security definer |
| [`stock_overview`](stock_overview.sql) | 4 | 0166_warehouse_credits | security definer |
| [`stock_period_totals`](stock_period_totals.sql) | 3 | 0166_warehouse_credits | invoker |
| [`stock_post_move`](stock_post_move.sql) | 3 | 0166_warehouse_credits | security definer |
| [`stock_previous_balance`](stock_previous_balance.sql) | 1 | 0166_warehouse_credits | security definer |
| [`stock_purchase_account`](stock_purchase_account.sql) | 1 | 0166_warehouse_credits | invoker |
| [`stock_reopen_month`](stock_reopen_month.sql) | 1 | 0120_stock_kardex | security definer |
| [`stock_revalue`](stock_revalue.sql) | 3 | 0166_warehouse_credits | security definer |
| [`stock_rows`](stock_rows.sql) | 4 | 0166_warehouse_credits | security definer |
| [`stock_shares`](stock_shares.sql) | 1 | 0166_warehouse_credits | invoker |
| [`stock_valuate`](stock_valuate.sql) | 3 | 0166_warehouse_credits | security definer |
| [`submit_exercise`](submit_exercise.sql) | 2 | 0055_practice_integration | security definer |
| [`subsequent_events_overview`](subsequent_events_overview.sql) | 1 | 0137_errors_estimates_related | security definer |
| [`syn_amount`](syn_amount.sql) | 1 | 0086_synthetic_companies | invoker |
| [`syn_cif`](syn_cif.sql) | 1 | 0086_synthetic_companies | invoker |
| [`syn_int`](syn_int.sql) | 1 | 0086_synthetic_companies | invoker |
| [`syn_nif`](syn_nif.sql) | 1 | 0086_synthetic_companies | invoker |
| [`syn_rand`](syn_rand.sql) | 1 | 0086_synthetic_companies | invoker |
| [`synthetic_prepare`](synthetic_prepare.sql) | 2 | 0117_payroll_irpf | invoker |
| [`synthetic_profiles`](synthetic_profiles.sql) | 1 | 0086_synthetic_companies | invoker |
| [`synthetic_progress`](synthetic_progress.sql) | 1 | 0087_synthetic_batches | invoker |
| [`synthetic_run`](synthetic_run.sql) | 1 | 0087_synthetic_batches | invoker |
| [`synthetic_step`](synthetic_step.sql) | 1 | 0087_synthetic_batches | invoker |
| [`synthetic_version`](synthetic_version.sql) | 1 | 0086_synthetic_companies | invoker |
| [`tax_accounts`](tax_accounts.sql) | 1 | 0082_tax_dashboard | invoker |
| [`tax_carry_items`](tax_carry_items.sql) | 1 | 0161_tax_year_end | invoker |
| [`tax_due_date`](tax_due_date.sql) | 1 | 0154_chat_taxes | invoker |
| [`tax_form_boxes`](tax_form_boxes.sql) | 4 | 0163_intra_eu_periods | invoker |
| [`tax_form_lines`](tax_form_lines.sql) | 4 | 0163_intra_eu_periods | invoker |
| [`tax_id_key`](tax_id_key.sql) | 1 | 0164_withholdings_when_due | invoker |
| [`tax_moves_at`](tax_moves_at.sql) | 1 | 0082_tax_dashboard | security definer |
| [`tax_rate_text`](tax_rate_text.sql) | 1 | 0010_tax_setup | invoker |
| [`tax_settlement_calc`](tax_settlement_calc.sql) | 7 | 0161_tax_year_end | invoker |
| [`temp_capacity`](temp_capacity.sql) | 1 | 0072_temporary_companies | security definer |
| [`temp_cleanup`](temp_cleanup.sql) | 2 | 0085_permissions_ownership | security definer |
| [`temp_expired`](temp_expired.sql) | 1 | 0072_temporary_companies | invoker |
| [`temp_heartbeat`](temp_heartbeat.sql) | 1 | 0072_temporary_companies | security definer |
| [`temp_leave`](temp_leave.sql) | 1 | 0072_temporary_companies | security definer |
| [`temp_status`](temp_status.sql) | 1 | 0072_temporary_companies | security definer |
| [`template_parent`](template_parent.sql) | 1 | 0008_import_accounts | invoker |
| [`termination_calc`](termination_calc.sql) | 1 | 0118_payroll_termination | security definer |
| [`termination_compare`](termination_compare.sql) | 1 | 0118_payroll_termination | security definer |
| [`termination_compute`](termination_compute.sql) | 3 | 0146_seasonal_payroll | invoker |
| [`termination_unfair_amount`](termination_unfair_amount.sql) | 1 | 0119_labour_variance | invoker |
| [`tf_row`](tf_row.sql) | 1 | 0051_tax_forms | invoker |
| [`tg_application_within_pending`](tg_application_within_pending.sql) | 1 | 0160_refunds_and_locks | trigger |
| [`tg_cash_account_default`](tg_cash_account_default.sql) | 1 | 0103_treasury_accounts_transfers_advances | trigger |
| [`tg_company_add_admin`](tg_company_add_admin.sql) | 1 | 0001_core | trigger |
| [`tg_company_copy_coa`](tg_company_copy_coa.sql) | 1 | 0002_chart_of_accounts | trigger |
| [`tg_company_rules`](tg_company_rules.sql) | 6 | 0095_equity_and_company_rules | trigger |
| [`tg_company_vat_regime`](tg_company_vat_regime.sql) | 1 | 0019_reverse_charge_surcharge | trigger |
| [`tg_entry_adjust_reverse`](tg_entry_adjust_reverse.sql) | 11 | 0137_errors_estimates_related | trigger |
| [`tg_entry_asset_reverse`](tg_entry_asset_reverse.sql) | 2 | 0046_asset_impairment | trigger |
| [`tg_entry_bill_reverse`](tg_entry_bill_reverse.sql) | 1 | 0106_bills_portfolio | trigger |
| [`tg_entry_check_inverse`](tg_entry_check_inverse.sql) | 3 | 0104_treasury_forecast | trigger |
| [`tg_entry_controlled_accounts`](tg_entry_controlled_accounts.sql) | 1 | 0036_controlled_accounts | trigger |
| [`tg_entry_fx_reverse`](tg_entry_fx_reverse.sql) | 1 | 0130_foreign_currency | trigger |
| [`tg_entry_invoice_reverse`](tg_entry_invoice_reverse.sql) | 1 | 0011_invoices | trigger |
| [`tg_entry_payment_reverse`](tg_entry_payment_reverse.sql) | 1 | 0035_payments | trigger |
| [`tg_entry_prevent_delete`](tg_entry_prevent_delete.sql) | 1 | 0004_journal_entries | trigger |
| [`tg_entry_pro_rata_reverse`](tg_entry_pro_rata_reverse.sql) | 1 | 0020_pro_rata | trigger |
| [`tg_entry_validate`](tg_entry_validate.sql) | 3 | 0095_equity_and_company_rules | trigger |
| [`tg_entry_work_month`](tg_entry_work_month.sql) | 1 | 0069_monthly_accounting | trigger |
| [`tg_export_company_gone`](tg_export_company_gone.sql) | 1 | 0148_public_export_api | trigger |
| [`tg_export_entries_deleted`](tg_export_entries_deleted.sql) | 1 | 0148_public_export_api | trigger |
| [`tg_financial_asset_category`](tg_financial_asset_category.sql) | 1 | 0128_financial_assets | trigger |
| [`tg_fiscal_year_rules`](tg_fiscal_year_rules.sql) | 1 | 0095_equity_and_company_rules | trigger |
| [`tg_fiscal_year_status`](tg_fiscal_year_status.sql) | 1 | 0017_year_closing | trigger |
| [`tg_gl_account_block_default`](tg_gl_account_block_default.sql) | 1 | 0013_balance_rules | trigger |
| [`tg_gl_account_protect`](tg_gl_account_protect.sql) | 1 | 0099_special_lines_and_account_guard | trigger |
| [`tg_gl_account_validate`](tg_gl_account_validate.sql) | 1 | 0002_chart_of_accounts | trigger |
| [`tg_import_batch_temporary`](tg_import_batch_temporary.sql) | 1 | 0072_temporary_companies | trigger |
| [`tg_import_lines_caps`](tg_import_lines_caps.sql) | 1 | 0072_temporary_companies | trigger |
| [`tg_invoice_due_date`](tg_invoice_due_date.sql) | 1 | 0035_payments | trigger |
| [`tg_invoice_line_asset_cost`](tg_invoice_line_asset_cost.sql) | 3 | 0165_assets_by_invoice_line | trigger |
| [`tg_invoice_loan_credit_memo`](tg_invoice_loan_credit_memo.sql) | 1 | 0063_financing_integration | trigger |
| [`tg_invoice_protect`](tg_invoice_protect.sql) | 2 | 0130_foreign_currency | trigger |
| [`tg_line_set_partner`](tg_line_set_partner.sql) | 1 | 0009_partners | trigger |
| [`tg_line_set_tax_code`](tg_line_set_tax_code.sql) | 2 | 0021_journal_import | trigger |
| [`tg_line_tax_period_lock`](tg_line_tax_period_lock.sql) | 3 | 0021_journal_import | trigger |
| [`tg_line_validate`](tg_line_validate.sql) | 4 | 0094_integrity_hardening | trigger |
| [`tg_partner_account`](tg_partner_account.sql) | 1 | 0094_integrity_hardening | trigger |
| [`tg_partner_equivalence`](tg_partner_equivalence.sql) | 1 | 0019_reverse_charge_surcharge | trigger |
| [`tg_partner_same_company`](tg_partner_same_company.sql) | 1 | 0100_regime_new_company_and_partner_guard | trigger |
| [`tg_partner_sync_account_name`](tg_partner_sync_account_name.sql) | 1 | 0009_partners | trigger |
| [`tg_partner_validate`](tg_partner_validate.sql) | 1 | 0009_partners | trigger |
| [`tg_partner_withholding_validate`](tg_partner_withholding_validate.sql) | 1 | 0033_withholding_rules | trigger |
| [`tg_period_insert`](tg_period_insert.sql) | 1 | 0095_equity_and_company_rules | trigger |
| [`tg_pro_rata_protect`](tg_pro_rata_protect.sql) | 1 | 0020_pro_rata | trigger |
| [`tg_protect_data_owner`](tg_protect_data_owner.sql) | 1 | 0030_protect_data_owner | trigger |
| [`tg_tax_settlement_protect`](tg_tax_settlement_protect.sql) | 1 | 0012_tax_settlement | trigger |
| [`tg_tax_settlement_validate`](tg_tax_settlement_validate.sql) | 1 | 0010_tax_setup | trigger |
| [`tg_tax_setup_special_accounts`](tg_tax_setup_special_accounts.sql) | 1 | 0019_reverse_charge_surcharge | trigger |
| [`tg_tax_setup_validate`](tg_tax_setup_validate.sql) | 2 | 0019_reverse_charge_surcharge | trigger |
| [`tg_withholding_auto_setup`](tg_withholding_auto_setup.sql) | 1 | 0018_withholding_exempt | trigger |
| [`tg_withholding_setup_validate`](tg_withholding_setup_validate.sql) | 1 | 0018_withholding_exempt | trigger |
| [`tg_year_closing_protect`](tg_year_closing_protect.sql) | 1 | 0017_year_closing | trigger |
| [`timesheets_month`](timesheets_month.sql) | 1 | 0135_advisory_case | security definer |
| [`trial_balance`](trial_balance.sql) | 4 | 0077_large_companies | security definer |
| [`tutor_criteria_checks`](tutor_criteria_checks.sql) | 1 | 0026_tutor_checks | invoker |
| [`unbilled_sales`](unbilled_sales.sql) | 1 | 0159_advances_numbering | invoker |
| [`uncollected_advances`](uncollected_advances.sql) | 1 | 0159_advances_numbering | invoker |
| [`undo_bill_step`](undo_bill_step.sql) | 2 | 0107_bills_discount_factoring | security definer |
| [`undo_estimate_change`](undo_estimate_change.sql) | 1 | 0137_errors_estimates_related | security definer |
| [`undo_goods_count`](undo_goods_count.sql) | 1 | 0131_retail_case | security definer |
| [`undo_prior_period_adjustment`](undo_prior_period_adjustment.sql) | 1 | 0137_errors_estimates_related | security definer |
| [`undo_remittance`](undo_remittance.sql) | 2 | 0107_bills_discount_factoring | security definer |
| [`undo_subsequent_event`](undo_subsequent_event.sql) | 1 | 0137_errors_estimates_related | security definer |
| [`unmatch`](unmatch.sql) | 1 | 0105_bank_reconciliation | security definer |
| [`unreceived_purchases`](unreceived_purchases.sql) | 1 | 0160_refunds_and_locks | invoker |
| [`usali_case_cardon`](usali_case_cardon.sql) | 1 | 0147_usali_statement | security definer |
| [`usali_cells`](usali_cells.sql) | 1 | 0147_usali_statement | security definer |
| [`usali_line_of`](usali_line_of.sql) | 1 | 0147_usali_statement | invoker |
| [`usali_lines`](usali_lines.sql) | 1 | 0147_usali_statement | invoker |
| [`usali_month`](usali_month.sql) | 1 | 0147_usali_statement | security definer |
| [`usali_nights`](usali_nights.sql) | 1 | 0147_usali_statement | security definer |
| [`usali_schedule`](usali_schedule.sql) | 1 | 0147_usali_statement | security definer |
| [`usali_section`](usali_section.sql) | 1 | 0147_usali_statement | invoker |
| [`usali_statement`](usali_statement.sql) | 1 | 0147_usali_statement | security definer |
| [`valid_eu_vat`](valid_eu_vat.sql) | 1 | 0163_intra_eu_periods | invoker |
| [`valid_spanish_tax_id`](valid_spanish_tax_id.sql) | 1 | 0009_partners | invoker |
| [`validate_proposed_entry`](validate_proposed_entry.sql) | 3 | 0033_withholding_rules | invoker |
| [`virtual_card_preview`](virtual_card_preview.sql) | 1 | 0144_hotel_allotments_virtual_card | security definer |
| [`web_usage`](web_usage.sql) | 1 | 0034_web_usage | security definer |
| [`wip_figures`](wip_figures.sql) | 1 | 0135_advisory_case | security definer |
| [`wip_month_end`](wip_month_end.sql) | 1 | 0135_advisory_case | security definer |
| [`withholding_annual`](withholding_annual.sql) | 1 | 0164_withholdings_when_due | invoker |
| [`withholding_detail`](withholding_detail.sql) | 1 | 0164_withholdings_when_due | invoker |
| [`withholding_events`](withholding_events.sql) | 1 | 0164_withholdings_when_due | invoker |
| [`withholding_form_of`](withholding_form_of.sql) | 1 | 0164_withholdings_when_due | invoker |
| [`withholding_manual`](withholding_manual.sql) | 1 | 0164_withholdings_when_due | invoker |
| [`withholding_setup_core`](withholding_setup_core.sql) | 1 | 0018_withholding_exempt | invoker |
| [`withholding_split`](withholding_split.sql) | 1 | 0164_withholdings_when_due | security definer |
| [`withholding_summary`](withholding_summary.sql) | 4 | 0164_withholdings_when_due | invoker |
| [`withholding_waiting`](withholding_waiting.sql) | 1 | 0164_withholdings_when_due | invoker |
| [`work_month`](work_month.sql) | 1 | 0069_monthly_accounting | security definer |
| [`work_period`](work_period.sql) | 1 | 0069_monthly_accounting | security definer |
| [`write_off_receivable`](write_off_receivable.sql) | 1 | 0043_year_end_adjustments | security definer |
| [`year_account_balances`](year_account_balances.sql) | 1 | 0017_year_closing | invoker |
| [`year_closing_preview`](year_closing_preview.sql) | 12 | 0167_currency_and_loans | invoker |
