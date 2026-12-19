const options = document.querySelectorAll('[data-mode]')
const [first, second] = document.querySelectorAll('.row')
const vpn = second.querySelector('strong').textContent
const direct = first.querySelector('strong').textContent
for (const button of options) {
  button.addEventListener('click', () => {
    const all = button.dataset.mode === 'all'
    for (const item of options) item.setAttribute('aria-pressed', String(item === button))
    first.classList.toggle('via', all)
    first.querySelector('strong').textContent = all ? vpn : direct
  })
}
