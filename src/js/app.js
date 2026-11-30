// Dentro de la app Android (se identifica en el agente de usuario) la web se ve como una aplicacion.
if (/PlacetaEDUApp\//.test(navigator.userAgent)) document.documentElement.classList.add('en-app');
