import { useId } from 'react'
import '../lopi.css'

// LOPI (v1.18.0): el camarón del chat. Dibujo propio, sin librerías. Las partes que se mueven (antenas, cola, patas y ojos) van en su
// grupo y las mueve lopi.css; con «reducir movimiento» en el sistema se queda quieto. Es adorno: el nombre lo dice el texto de al lado.
export default function Lopi({ size = 64, still = false }) {
  const shell = `lopi${useId().replace(/[^\w-]/g, '')}`   // cada dibujo, su degradado: el de un panel oculto no se ve desde fuera
  const fill = `url(#${shell})`
  return (
    <svg className={`lopi${still ? ' quieto' : ''}`} viewBox="0 0 96 96" width={size} height={size} aria-hidden="true" focusable="false">
      <defs>
        <radialGradient id={shell} cx=".38" cy=".25" r=".85"><stop offset="0" stopColor="#ffc9b0" /><stop offset=".5" stopColor="#ff9074" /><stop offset="1" stopColor="#ec624e" /></radialGradient>
      </defs>
      <g className="lopi-cola" fill={fill}>
        <path d="M31 62C22 52 11 50 7 54C9 62 20 67 30 66Z" /><path d="M31 64C20 63 9 69 9 75C16 79 26 75 32 68Z" /><path d="M32 66C24 72 19 81 23 86C31 86 36 77 36 69Z" />
      </g>
      <path className="lopi-patas" d="M64.9 53.8Q60.3 55.7 56.3 54.7M63.6 59.8Q58.4 59.7 55.2 57.1M59.5 65.0Q54.7 62.7 52.8 60.0M52.6 68.2Q49.0 63.8 48.6 60.5" fill="none" stroke="#e8654f" strokeWidth="2.6" strokeLinecap="round" />
      <path fill={fill} d="M29.1 19.2L31.4 17.7L33.9 16.4L36.4 15.3L39.0 14.3L41.7 13.5L44.4 13.0L47.2 12.6L49.9 12.4L52.7 12.4L55.4 12.7L58.2 13.1L60.8 13.7L63.5 14.5L66.0 15.4L68.5 16.6L70.9 17.9L73.2 19.4L75.3 21.0L77.4 22.8L79.3 24.7L81.0 26.8L82.6 28.9L84.1 31.2L85.3 33.5L86.4 35.9L87.4 38.4L88.1 41.0L88.7 43.5L89.0 46.1L89.2 48.7L89.2 51.3L89.1 53.9L88.7 56.5L88.2 59.0L87.4 61.5L86.6 63.9L85.5 66.2L84.3 68.5L83.0 70.6L81.5 72.6L79.8 74.5L78.1 76.3L76.2 78.0L74.2 79.5L72.2 80.8L70.0 82.0L67.8 83.1L65.6 83.9L63.2 84.6L60.9 85.2L58.5 85.6L56.1 85.8L53.8 85.8L51.4 85.7L49.1 85.4L46.8 84.9L44.5 84.3L42.4 83.5L40.3 82.6L38.2 81.5L36.3 80.3L34.5 79.0L32.7 77.6L31.1 76.0L29.6 74.4L28.3 72.6L27.0 70.8L26.0 68.9L25.0 67.0L24.2 65.0L35.4 59.8L36.1 60.8L36.9 61.8L37.8 62.7L38.7 63.5L39.7 64.3L40.7 65.0L41.8 65.6L42.9 66.1L43.9 66.5L45.1 66.9L46.2 67.2L47.3 67.4L48.4 67.5L49.5 67.5L50.6 67.5L51.7 67.3L52.8 67.1L53.8 66.9L54.8 66.5L55.8 66.1L56.7 65.7L57.6 65.2L58.4 64.6L59.2 64.0L59.9 63.3L60.6 62.6L61.2 61.9L61.8 61.1L62.3 60.3L62.7 59.5L63.0 58.6L63.4 57.8L63.6 56.9L63.8 56.1L63.9 55.2L63.9 54.3L63.9 53.5L63.9 52.6L63.8 51.8L63.6 51.0L63.4 50.2L63.1 49.4L62.7 48.7L62.4 48.0L62.0 47.4L61.5 46.7L61.0 46.1L60.5 45.6L60.0 45.1L59.4 44.6L58.8 44.2L58.2 43.8L57.5 43.5L56.9 43.2L56.2 43.0L55.5 42.8L54.9 42.7L54.2 42.6L53.5 42.5L52.8 42.5L52.2 42.6L51.5 42.7L50.9 42.8L50.2 42.9L49.6 43.1L49.0 43.4L48.5 43.6L47.9 43.9L47.4 44.3L46.8 44.6Z" />
      <path d="M83.4 31.6Q74.9 43.2 62.1 46.1M88.5 50.1Q76.2 55.8 64.7 52.0M83.6 68.1Q71.0 67.4 63.9 58.9M70.7 80.8Q60.8 74.9 59.5 64.9M53.7 85.0Q48.2 76.2 52.0 68.2M37.6 80.2Q36.6 71.0 43.2 67.2"
            fill="none" stroke="#d94f3d" strokeOpacity=".5" strokeWidth="1.8" strokeLinecap="round" />
      <g className="lopi-antenas" fill="none" stroke="#f0705a" strokeWidth="2.2" strokeLinecap="round"><path d="M22 24C14 14 8 12 2 16" /><path d="M26 20C23 9 16 5 8 6" /></g>
      <path d="M29 18C27 13 27 8 30 4C36 7 42 11 45 17Z" fill={fill} />
      <ellipse cx="36" cy="33" rx="23" ry="19.5" fill={fill} />
      <g className="lopi-ojos">
        <g fill="#1d2330"><ellipse cx="26" cy="32" rx="3.4" ry="4.8" /><ellipse cx="39" cy="32" rx="3.4" ry="4.8" /></g>
        <g fill="#fff"><circle cx="27.2" cy="30" r="1.2" /><circle cx="40.2" cy="30" r="1.2" /></g>
      </g>
      <path d="M29.5 39.5Q32.5 42.5 35.5 39.5" fill="none" stroke="#1d2330" strokeWidth="1.8" strokeLinecap="round" />
      <g fill="#ff5f6b" opacity=".45"><ellipse cx="20" cy="39" rx="3.4" ry="2.2" /><ellipse cx="46" cy="39" rx="3.4" ry="2.2" /></g>
    </svg>
  )
}
