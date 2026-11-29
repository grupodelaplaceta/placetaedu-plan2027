// Los enlaces antiguos (p. ej. los de la API /pathways) siguen funcionando: se reenvian al campus conservando los parametros.
location.replace(new URL('../campus.html', import.meta.url).href + location.search);
