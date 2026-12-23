import asyncio
# Фон вікна DMG (docs/specs/installer-dmg.md). Запуск: python3 make-background.py — потрібен playwright (pip install playwright; playwright install chromium).
from playwright.async_api import async_playwright
W,H=660,420
MARK=lambda s,ink: f'<svg width="{s}" height="{s}" viewBox="0 0 24 24"><path d="M7.2 4.2V17.5H14.6" fill="none" stroke="{ink}" stroke-width="3.6" stroke-linecap="round" stroke-linejoin="round"/><circle cx="19.6" cy="17.5" r="2.6" fill="#FF7A45"/></svg>'
def page(theme):
    if theme=='light':
        bg='radial-gradient(120% 90% at 15% 0%, #FFF1EA 0%, #F7F5F2 45%, #EFEDEA 100%)'; ink='#1B1C21'; mut='#6B6F78'; slot='rgba(0,0,0,0.035)'; slotb='rgba(0,0,0,0.06)'
    else:
        bg='radial-gradient(120% 90% at 15% 0%, #3A2A22 0%, #1E1B1E 50%, #141519 100%)'; ink='#ECEDEF'; mut='#A3A8B3'; slot='rgba(255,255,255,0.04)'; slotb='rgba(255,255,255,0.07)'
    # icon centers in Finder coords: (165,215) and (495,215), icon 128
    arrow=(f'<svg width="{W}" height="{H}" style="position:absolute;left:0;top:0">'
           f'<defs><marker id="h" viewBox="0 0 10 10" refX="7" refY="5" markerWidth="7" markerHeight="7" orient="auto"><path d="M1 1 L8 5 L1 9" fill="none" stroke="#FF7A45" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"/></marker></defs>'
           f'<path d="M262 206 C 300 178, 360 178, 398 206" fill="none" stroke="#FF7A45" stroke-width="2.4" stroke-linecap="round" stroke-dasharray="1 7" marker-end="url(#h)"/></svg>')
    slots=''.join(f'<div style="position:absolute;left:{x-84}px;top:{140}px;width:168px;height:168px;border-radius:32px;background:{slot};box-shadow: inset 0 0 0 1px {slotb}"></div>' for x in (165,495))
    return f'''<!doctype html><html><head><meta charset="utf-8"><link href="https://fonts.googleapis.com/css2?family=Inter:wght@400;600;700&display=swap" rel="stylesheet">
<style>body{{margin:0}}#c{{position:relative;width:{W}px;height:{H}px;background:{bg};font-family:Inter,-apple-system,sans-serif;overflow:hidden}}</style></head><body><div id="c">
<div style="position:absolute;left:0;right:0;top:34px;display:flex;flex-direction:column;align-items:center;gap:5px">
<div style="display:flex;align-items:center;gap:8px;color:{ink};font-weight:700;font-size:18px;letter-spacing:-.01em">{MARK(22,ink)}Lebase</div>
<div style="font-size:13.5px;font-weight:600;color:{ink};opacity:.82;letter-spacing:-.005em">Збирає розкидане. Показує важливе.</div>
<div style="font-size:12px;color:{mut};margin-top:6px">Перетягни Lebase у «Програми»</div></div>
{slots}{arrow}
<div style="position:absolute;left:0;right:0;bottom:26px;text-align:center;font-size:11px;color:{mut};opacity:.85">Потім відкрий з «Програм» або Spotlight — налаштування займе ~5 хвилин</div>
</div></body></html>'''
async def main():
    async with async_playwright() as p:
        b=await p.chromium.launch()
        for theme in ('light','dark'):
            open(f'{theme}.html','w').write(page(theme))
            for sc,suf in ((1,''),(2,'@2x')):
                pg=await b.new_page(viewport={'width':W,'height':H},device_scale_factor=sc)
                import os; await pg.goto('file://'+os.path.abspath(f'{theme}.html')); await pg.wait_for_timeout(600)
                await (await pg.query_selector('#c')).screenshot(path=f'dmg-background-{theme}{suf}.png'); await pg.close()
        await b.close()
asyncio.run(main())
