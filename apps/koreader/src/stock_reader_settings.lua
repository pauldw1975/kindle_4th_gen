return {
    home_dir = os.getenv("KINDLE_BOOK_DIR") or "/books",
    document_metadata_folder = "dir",
    language = "en",
    -- KOReader's Large screen DPI preset scales labels, icons, and tap targets.
    screen_dpi = 240,
    -- Avoid monochrome invert feedback on the Kindle Touch's e-ink panel.
    flash_keyboard = false,
    flash_ui = false,
    copt_font_size = 24,
    copt_font_base_weight = 1,
    kopt_contrast = 1.5,
}
