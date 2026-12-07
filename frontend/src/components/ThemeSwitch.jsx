import { Moon, Sun } from 'lucide-react'
import { useI18n } from '../i18n'
import { ICON } from '../icons'
import { setTheme } from '../theme'
import { useTheme } from '../useTheme'

// Botón de la cabecera: con el tema claro enseña la luna (pasar a oscuro) y con el oscuro, el sol
export default function ThemeSwitch() {
  const { t } = useI18n()
  const theme = useTheme()
  const next = theme === 'dark' ? 'light' : 'dark'
  const label = t(next === 'dark' ? 'themeDark' : 'themeLight')
  return (
    <button type="button" className="boton-tema" aria-label={label} title={label} onClick={() => setTheme(next)}>
      {theme === 'dark' ? <Sun {...ICON} /> : <Moon {...ICON} />}
    </button>
  )
}
