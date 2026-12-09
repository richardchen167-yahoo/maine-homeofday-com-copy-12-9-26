import { useEffect, useRef } from 'react';

export default function ExternalFooter() {
  const wrapperRef = useRef<HTMLDivElement>(null);

  useEffect(() => {
    const controller = new AbortController();
    (async () => {
      try {
        const res = await fetch('https://allofday.com/footer.html', {
          signal: controller.signal,
          mode: 'cors',
        });
        if (!res.ok) throw new Error('fetch failed');
        const html = await res.text();
        if (wrapperRef.current) {
          wrapperRef.current.innerHTML = html;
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
        if (wrapperRef.current) {
          wrapperRef.current.innerHTML = `
            <footer style="background:#1c1917;color:#a8a29e;padding:24px 20px;text-align:center;font-family:sans-serif;font-size:13px;">
              <p style="margin:0 0 8px;">© ${new Date().getFullYear()} AllofDay.com Network — HomesofDay.com</p>
              <p style="margin:0;">
                <a href="https://allofday.com/privacy.html" style="color:#d6d3d1;margin:0 8px;">Privacy</a>
                <a href="https://allofday.com/terms.html" style="color:#d6d3d1;margin:0 8px;">Terms</a>
                <a href="https://allofday.com/contact.html" style="color:#d6d3d1;margin:0 8px;">Contact</a>
              </p>
            </footer>`;
        }
      }
    })();
    return () => controller.abort();
  }, []);

  return <div ref={wrapperRef} />;
}
