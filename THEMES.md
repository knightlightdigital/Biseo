# Biseo CSS Color Schemes

Biseo uses **standard CSS custom properties (`:root { --biseo-*: ...; }`)** for all color schemes so themes are easy to tweak, share, and contribute.

## Built-In Themes

Located in [`Sources/BiseoCore/Resources/Themes/`](Sources/BiseoCore/Resources/Themes/):
- **`biseo-hanji.css`** *(Default)* — Warm hanji paper (`#FAF8F4`), sumi charcoal (`#4F4C47`), and muted brass (`#C9AC86` / `#A6865B`) matching the Biseo icon.
- **`biseo-sumi.css`** — Dark sumi charcoal (`#1E1D1B`) with warm brass (`#C9AC86`) accents.

## Installing or Testing a Custom CSS Theme

You can add a `.css` theme in any of three ways:
1. Open **Biseo → Settings (`⌘,`) → Appearance** and click **Import CSS Theme...**
2. Drop any `.css` file into `~/Library/Application Support/Biseo/Themes/` (available across all vaults).
3. Drop any `.css` file into `<your-vault>/.biseo/themes/` (portable with your vault).

## Contributing a Theme

1. Create a new `.css` file (e.g., `my-theme.css`) using the template below.
2. Any omitted variable automatically falls back to `Biseo Hanji`, so minimal overrides work too!
3. Supported CSS color formats: `#RGB`, `#RRGGBB`, `#RRGGBBAA`, `rgb(r, g, b)`, `rgba(r, g, b, a)`.
4. To contribute a built-in theme to Biseo, place your `.css` file in `Sources/BiseoCore/Resources/Themes/` and open a pull request.

### Theme Template

```css
/*
 * @theme-name: My Custom Theme
 * @theme-id: my-custom-theme
 * @theme-author: Your Name
 * @theme-appearance: light
 * @theme-description: Short description of your palette.
 */

:root {
  --biseo-bg: #FAF8F4;
  --biseo-bg-secondary: #F2EEE6;
  --biseo-surface: #FFFFFF;
  --biseo-border: #E2DBD0;

  --biseo-text: #36332F;
  --biseo-text-secondary: #4F4C47;
  --biseo-text-muted: #8C857A;

  --biseo-accent: #A6865B;
  --biseo-accent-soft: #C9AC86;
  --biseo-accent-contrast: #FFFFFF;

  --biseo-tag-bg: #EFE7D9;
  --biseo-tag-text: #7D623F;

  --biseo-link: #8C6D46;
  --biseo-code-bg: #F1ECE3;
  --biseo-code-text: #4F4C47;
  --biseo-task-accent: #A6865B;
  --biseo-success: #5B8260;
  --biseo-warning: #C48B3B;
  --biseo-danger: #B8524A;
}
```
