import { useEffect, useRef } from 'react';

export default function ExternalHeader() {
  const wrapperRef = useRef<HTMLDivElement>(null);

  useEffect(() => {
    const controller = new AbortController();
    (async () => {
      try {
        const res = await fetch('https://allofday.com/header.html', {
          signal: controller.signal,
          mode: 'cors',
        });
        if (!res.ok) throw new Error('fetch failed');
        const html = await res.text();
        if (wrapperRef.current) {
          wrapperRef.current.innerHTML = html;
          // Re-execute any inline scripts
          wrapperRef.current.querySelectorAll('script').forEach((oldScript) => {
            const newScript = document.createElement('script');
            Array.from(oldScript.attributes).forEach((attr) =>
              newScript.setAttribute(attr.name, attr.value)
            );
            newScript.textContent = oldScript.textContent;
            oldScript.parentNode?.replaceChild(newScript, oldScript);
          });
        }
      } catch {
        // Render fallback header
        if (wrapperRef.current) {
          wrapperRef.current.innerHTML = `
            <div style="background:#92400e;color:#fff;padding:10px 20px;display:flex;align-items:center;justify-content:space-between;font-family:sans-serif;font-size:14px;">
              <a href="https://allofday.com" style="color:#fff;text-decoration:none;font-weight:700;font-size:16px;">AllofDay.com</a>
              <nav style="display:flex;gap:16px;">
                <a href="https://homesofday.com" style="color:#fde68a;text-decoration:none;">Homes</a>
                <a href="https://factofday.com" style="color:#fff;text-decoration:none;">Facts</a>
                <a href="https://quoteofday.com" style="color:#fff;text-decoration:none;">Quotes</a>
                <a href="https://jokeofday.com" style="color:#fff;text-decoration:none;">Jokes</a>
              </nav>
            </div>`;
        }
      }
    })();
    return () => controller.abort();
  }, []);

  return (
    <div className="external-header-wrapper">
      <div ref={wrapperRef} />
    </div>
  );
}
