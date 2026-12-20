// This example starts with a saved browser-only selection.
const toggle = document.getElementById('smart-toggle')
const routes = document.getElementById('routes')
const message = document.getElementById('demo-status')
const enabledText = message.textContent

toggle.addEventListener('click', () => {
  const enabled = toggle.getAttribute('aria-checked') !== 'true'
  toggle.setAttribute('aria-checked', String(enabled))
  for (const row of routes.querySelectorAll('[data-container]')) {
    row.classList.toggle('via', enabled)
    row.querySelector('strong').textContent = enabled ? routes.dataset.smart : routes.dataset.direct
  }
  message.textContent = enabled ? enabledText : message.dataset.off
})
toggle.hidden = false
document.getElementById('demo-hint').hidden = false
