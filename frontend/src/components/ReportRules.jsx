import { useI18n } from '../i18n'
import { REPORT_RULES } from '../reportRules'

// v0.61.2 · REGLAS QUE SIGUE ESTE INFORME (ADR 0068): cada informe enseña, plegadas, las reglas con las que se hace
// (de la página de cuadre del tablero de Power BI de Diosvely), para que se pueda revisar sin leer el código.
//   which: 'balance' | 'pyg' | 'ratios'
export default function ReportRules({ which }) {
  const { t } = useI18n()
  return (
    <details className="reglas-informe">
      <summary>{t('rules.title')}</summary>
      <p className="ayuda">{t('rules.intro')}</p>
      <dl>
        {REPORT_RULES[which].map((r) => (
          <div key={r} className="regla"><dt>{r}</dt><dd>{t(`rules.${r}`)}</dd></div>
        ))}
      </dl>
    </details>
  )
}
