// v1.21.6 · por qué se rectifica una factura recibida (ADR 0137). Las mismas causas que erp.credit_memo_period
export const CAUSES = ['return_discount', 'bad_debt', 'law_error', 'insolvency', 'other']
// Con estas, lo deducido baja en el trimestre en que llega la rectificativa (Ley 37/1992, art. 114; Ley 20/1991, art. 44)
export const byReception = (cause) => ['return_discount', 'bad_debt', 'law_error'].includes(cause)
