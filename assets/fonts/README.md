# Tipografías de los certificados
Para que los PDF salgan con la tipografía de marca, copia aquí estos archivos TrueType **estáticos** (licencia OFL, de Google Fonts):
- `Sora-ExtraBold.ttf` (títulos, nombre y curso)
- `PlusJakartaSans-Regular.ttf` y `PlusJakartaSans-Bold.ttf` (texto)
Los archivos variables (`[wght]`) no sirven para incrustar en negrita: usa las instancias estáticas. Sin ellos, el generador usa Helvetica.
Para la web, las mismas familias en WOFF2 van en `src/fonts/` (`Sora-Variable.woff2`, `PlusJakartaSans-Variable.woff2`).
