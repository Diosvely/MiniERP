import { useId } from 'react'
import '../lopi.css'

// LOPI (v1.18.0): el camarón del chat. Dibujo propio, sin librerías. Las partes que se mueven (antenas, cola, patas y ojo) van en su
// grupo y las mueve lopi.css; con «reducir movimiento» en el sistema se queda quieto. Es adorno: el nombre lo dice el texto de al lado.
export default function Lopi({ size = 64, still = false }) {
  const id = `lopi${useId().replace(/[^\w-]/g, '')}`   // cada dibujo, sus degradados: los de un panel oculto no se ven desde fuera
  const shell = `url(#${id}c)`, flesh = `url(#${id}r)`   // caparazón y carne
  return (
    <svg className={`lopi${still ? ' quieto' : ''}`} viewBox="0 0 960 960" width={size} height={size} aria-hidden="true" focusable="false">
      <defs>
      <linearGradient id={`${id}c`} x1="0" y1="0" x2=".7" y2="1"><stop offset="0" stopColor="#ffb08a"/><stop offset=".35" stopColor="#ff5f35"/><stop offset="1" stopColor="#e8330f"/></linearGradient>
      <linearGradient id={`${id}r`} x1="0" y1="0" x2=".5" y2="1"><stop offset="0" stopColor="#f0322a"/><stop offset="1" stopColor="#b80f22"/></linearGradient>
      </defs>
      <g transform="translate(-20)">
      <g className="lopi-antenas" fill="none" stroke="#e2502c" strokeWidth="9" strokeLinecap="round"><path d="M250 172C190 120 165 70 150 18"/><path d="M262 188C180 120 110 88 40 112" stroke="#f0a47e"/><path d="M330 262C230 205 150 215 78 262"/></g>
      <g className="lopi-cola" fill={shell} stroke="#d8341a" strokeWidth="5" strokeLinejoin="round">
      <path d="M430 800C350 720 355 600 415 535C465 590 480 700 452 800Z"/><path d="M425 815C310 760 270 640 312 545C385 600 425 700 440 800Z"/><path d="M428 850C350 830 300 760 296 690C360 705 420 750 450 800Z"/></g>
      <g className="lopi-patas" fill="none" strokeLinecap="round" strokeLinejoin="round">
      <path d="M735 530L625 540Q580 560 560 605M735 580L620 590Q570 610 545 655M725 635L635 635Q595 655 578 700" stroke="#f3b797" strokeWidth="20"/>
      <path d="M560 415L430 350L345 385M590 440L450 405L395 435M615 462L510 470L450 480" stroke="#d92b1c" strokeWidth="17"/>
      <path d="M345 385Q275 435 255 530M395 435Q340 480 330 555M450 480Q400 495 380 545" stroke="#f3b797" strokeWidth="17"/>
      </g>
      <path d="M586 928Q487 937 406 879Q414 803 474 770Q540 755 588 788Z" fill={shell} stroke="#cf2c14" strokeWidth="5" strokeLinejoin="round"/>
      <path d="M766 883Q686 943 563 934Q536 853 574 785Q632 740 685 745Z" fill={shell} stroke="#cf2c14" strokeWidth="5" strokeLinejoin="round"/>
      <path d="M898 749Q860 843 750 900Q681 835 673 749Q694 684 739 664Z" fill={shell} stroke="#cf2c14" strokeWidth="5" strokeLinejoin="round"/>
      <path d="M941 565Q958 665 893 772Q792 747 732 673Q714 612 742 576Z" fill={shell} stroke="#cf2c14" strokeWidth="5" strokeLinejoin="round"/>
      <path d="M882 383Q949 461 949 588Q840 618 740 586Q694 549 701 508Z" fill={shell} stroke="#cf2c14" strokeWidth="5" strokeLinejoin="round"/>
      <path d="M736 258Q835 290 901 399Q814 486 704 517Q649 514 638 477Z" fill={shell} stroke="#cf2c14" strokeWidth="5" strokeLinejoin="round"/>
      <path d="M586 900Q498 900 434 854L463 807Q525 808 587 824ZM750 855Q675 903 597 894L597 829Q647 796 706 781ZM866 732Q829 813 755 844L717 781Q738 726 781 686ZM901 567Q914 656 864 720L790 682Q776 626 794 573ZM846 408Q904 477 893 557L800 564Q757 527 748 476ZM716 302Q803 328 833 405L750 465Q694 459 663 420Z" fill={flesh} opacity=".62"/>
      <path d="M554 908Q494 911 442 872Q499 895 554 908ZM728 880Q679 916 613 908Q674 897 728 880ZM861 765Q840 824 777 849Q824 809 861 765ZM916 598Q931 659 887 713Q906 654 916 598ZM875 427Q922 471 911 540Q896 479 875 427ZM752 301Q816 312 841 379Q797 335 752 301Z" fill="#fff" opacity=".5"/><path d="M552 882Q560 858 546 835Q537 858 552 882ZM711 855Q703 827 678 812Q684 839 711 855ZM831 751Q807 729 775 727Q798 749 831 751ZM878 601Q843 595 812 609Q846 616 878 601ZM842 451Q805 466 782 494Q819 481 842 451ZM733 342Q708 377 702 416Q728 383 733 342Z" fill="#fff" opacity=".5"/>
      <path d="M205 112C330 135 470 150 560 180C640 205 710 235 742 268C735 340 705 415 655 462C560 475 465 420 415 330C360 270 270 205 205 112Z" fill={shell} stroke="#cf2c14" strokeWidth="5" strokeLinejoin="round"/>
      <path d="M412 205C520 190 640 225 706 285C695 350 670 405 638 436C560 442 490 400 445 325C420 285 405 245 412 205Z" fill={flesh} opacity=".8"/>
      <path d="M425 212C520 198 625 228 690 280C640 292 560 285 500 262C465 250 440 235 425 212Z" fill="#fff" opacity=".6"/>
      <path d="M205 112C330 148 450 160 560 190" fill="none" stroke="#fff" strokeOpacity=".55" strokeWidth="9" strokeLinecap="round"/>
      <path d="M655 330Q668 372 632 412" fill="none" stroke="#fff" strokeOpacity=".5" strokeWidth="10" strokeLinecap="round"/>
      <g className="lopi-ojos"><circle cx="378" cy="188" r="31" fill="#1c2a33"/><circle cx="367" cy="177" r="10" fill="#fff"/></g>
      </g>
    </svg>
  )
}
