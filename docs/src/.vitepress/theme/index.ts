// .vitepress/theme/index.ts
import { h, defineComponent, onMounted, onUnmounted, watch, nextTick } from 'vue'
import DefaultTheme from 'vitepress/theme'
import { useRoute } from 'vitepress'
import type { Theme as ThemeConfig } from 'vitepress'
import 'virtual:mathjax-styles.css';

import { 
  NolebaseEnhancedReadabilitiesMenu, 
  NolebaseEnhancedReadabilitiesScreenMenu, 
} from '@nolebase/vitepress-plugin-enhanced-readabilities/client'

import VersionPicker from "@/VersionPicker.vue"
import AuthorBadge from '@/AuthorBadge.vue'
import Authors from '@/Authors.vue'
import SidebarDrawerToggle from '@/SidebarDrawerToggle.vue'
// __DV_PLUGIN_COMPONENT_IMPORTS__

import { enhanceAppWithTabs } from 'vitepress-plugin-tabs/client'

import '@nolebase/vitepress-plugin-enhanced-readabilities/client/style.css'
import './style.css' // You could setup your own, or else a default will be copied.
import './docstrings.css' // You could setup your own, or else a default will be copied.
import './overrides.css' // You could setup your own, or else a default will be copied.

// `v-exec-scripts` runs the <script> tags inside a `v-html`'d block: innerHTML never executes
// scripts, so we re-create each one. `src` scripts are awaited so order holds (bundle before
// its callers). Used on interactive text/html output (WGLMakie/Bonito, Plotly) which the writer
// wraps in <ClientOnly> + this directive.
async function activateScripts(container: Element): Promise<void> {
  for (const old of Array.from(container.querySelectorAll('script'))) {
    const fresh = document.createElement('script')
    for (const attr of Array.from(old.attributes)) fresh.setAttribute(attr.name, attr.value)
    fresh.textContent = old.textContent
    const hasSrc = old.hasAttribute('src')
    const ran = hasSrc
      ? new Promise<void>((resolve) => {
          fresh.addEventListener('load', () => resolve(), { once: true })
          fresh.addEventListener('error', () => resolve(), { once: true })
        })
      : Promise.resolve()
    old.replaceWith(fresh) // inserting is what runs it; inline scripts run synchronously
    await ran
  }
}

// FinanceRoutines.jl: the page outline ("On this page") goes in the left sidebar, under the
// page being read, instead of in a right-hand column (hidden in style.css). It lists the page's
// h2 and h3 headings and marks the section on screen.
function outlineLinks(): HTMLAnchorElement[] {
  return Array.from(document.querySelectorAll<HTMLAnchorElement>('.fr-outline a'))
}

function markCurrentSection(): void {
  const links = outlineLinks()
  if (!links.length) return
  // no section is marked until the reader reaches the first heading
  let current = ''
  for (const a of links) {
    const target = document.getElementById(decodeURIComponent(a.hash.slice(1)))
    if (target && target.getBoundingClientRect().top < 120) current = a.hash
  }
  for (const a of links) {
    const on = a.hash === current
    a.classList.toggle('active', on)
    if (on) a.setAttribute('aria-current', 'location')
    else a.removeAttribute('aria-current')
  }
}

function buildOutline(): void {
  document.querySelectorAll('.fr-outline').forEach((el) => el.remove())
  const active = document.querySelector('.VPSidebar .VPSidebarItem.is-active')
  const headings = Array.from(document.querySelectorAll<HTMLElement>('.vp-doc h2[id], .vp-doc h3[id]'))
  if (!active || !headings.length) return
  const list = document.createElement('ul')
  list.className = 'fr-outline'
  for (const heading of headings) {
    const copy = heading.cloneNode(true) as HTMLElement
    copy.querySelectorAll('.header-anchor').forEach((el) => el.remove())
    const item = document.createElement('li')
    item.className = 'fr-outline-' + heading.tagName.toLowerCase()
    const link = document.createElement('a')
    link.href = '#' + encodeURIComponent(heading.id)
    link.textContent = (copy.textContent || '').trim()
    item.appendChild(link)
    list.appendChild(item)
  }
  active.appendChild(list)
  markCurrentSection()
}

const SidebarOutline = defineComponent({
  setup() {
    const route = useRoute()
    // the sidebar and the page update after the route: wait for both
    const rebuild = () => nextTick(() => setTimeout(buildOutline, 50))
    onMounted(() => {
      rebuild()
      window.addEventListener('scroll', markCurrentSection, { passive: true })
    })
    onUnmounted(() => window.removeEventListener('scroll', markCurrentSection))
    watch(() => route.path, rebuild, { flush: 'post' })
    return () => null
  },
})

export const Theme: ThemeConfig = {
  extends: DefaultTheme,
  Layout() {
    return h(DefaultTheme.Layout, null, {
      'nav-bar-content-after': () => [
        h(NolebaseEnhancedReadabilitiesMenu), // Enhanced Readabilities menu
      ],
      // A enhanced readabilities menu for narrower screens (usually smaller than iPad Mini)
      'nav-screen-content-after': () => h(NolebaseEnhancedReadabilitiesScreenMenu),
      // Sidebar drawer toggle button (to the left of search bar)
      'nav-bar-content-before': () => h(SidebarDrawerToggle),
      // The page outline, moved into the sidebar
      'sidebar-nav-after': () => h(SidebarOutline),
    })
  },
  enhanceApp({ app, router, siteData }) {
    enhanceAppWithTabs(app);
    app.component('VersionPicker', VersionPicker);
    app.component('AuthorBadge', AuthorBadge)
    app.component('Authors', Authors)

    // Execute the scripts inside interactive `text/html` outputs (WGLMakie/Bonito, Plotly, …)
    // once their `<ClientOnly>` wrapper has mounted on the client. `mounted` fires on the
    // initial client render and again whenever the page component is remounted by a
    // client-side navigation, so figures initialise instead of staying blank.
    app.directive('exec-scripts', {
      mounted(el: HTMLElement) {
        activateScripts(el)
      },
    })
    // __DV_PLUGIN_COMPONENT_REGISTRATIONS__
  }
}
export default Theme