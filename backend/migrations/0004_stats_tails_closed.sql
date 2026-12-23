-- MAIN-02i (21.11): хвостів закрито за тиждень і скільки з них — з агентом; необов'язкові (старі версії аппки не шлють).
ALTER TABLE stats ADD COLUMN tails_closed INTEGER;
ALTER TABLE stats ADD COLUMN tails_closed_with_agent INTEGER;
