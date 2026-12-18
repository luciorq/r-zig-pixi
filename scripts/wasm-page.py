"""The browser half of scripts/wasm-page.sh: open the page once per R code
in a headless Firefox (Selenium) and print what it shows.

  python -I wasm-page.py <page url> <code file>

The code file holds R snippets separated by lines of `---`; each one runs
in a fresh page load (index.html's ?e= query). Waits for the page's
`RDONE rc=` line (at most 300 s each); prints `=== <code>` and the page's
text for each, then `RESULT <n ok> <n run>`, counting rc=0 pages.
"""
import sys
import time
import urllib.parse

from selenium import webdriver
from selenium.webdriver.firefox.options import Options

url, code_file = sys.argv[1], sys.argv[2]
codes = [c.strip() for c in open(code_file, encoding="utf-8").read().split("\n---\n") if c.strip()]
opts = Options()
opts.add_argument("-headless")
driver = webdriver.Firefox(options=opts)
ok = 0
try:
    for code in codes:
        start = time.time()
        driver.get(url + "?e=" + urllib.parse.quote(code))
        text = ""
        while time.time() - start < 300:
            text = driver.find_element("id", "out").text
            if "RDONE rc=" in text:
                break
            time.sleep(1)
        print("=== %s (%.1f s)" % (code.splitlines()[0][:70], time.time() - start))
        print(text)
        if "RDONE rc=0" in text:
            ok += 1
    print("UA", driver.execute_script("return navigator.userAgent"))
finally:
    driver.quit()
print("RESULT %d %d" % (ok, len(codes)))
