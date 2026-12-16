import { enableAutoUnmount, mount } from '@vue/test-utils'
import { afterEach, expect, it, vi } from 'vitest'
import Crop from './index.vue'

enableAutoUnmount(afterEach)
afterEach(() => vi.restoreAllMocks())

function open(regionOnly = false) {
  const wrapper = mount(Crop, {
    props: { open: true, src: 'blob:test', busy: false, regionOnly },
    global: {
      stubs: {
        ElDialog: { template: '<section><slot/><slot name="footer"/></section>' },
        ElButton: { template: '<button><slot/></button>' },
        ElButtonGroup: { template: '<div><slot/></div>' },
      },
    },
  })
  const img = wrapper.get('img')
  Object.defineProperties(img.element, { naturalWidth: { value: 3200 }, naturalHeight: { value: 1200 } })
  const click = (label: string) => wrapper.findAll('button').find(b => b.text() === label)!.trigger('click')
  return { wrapper, img, click }
}

it('rotates the preview and crop together, exporting at the original pixel density', async () => {
  const ctx = { translate: vi.fn(), rotate: vi.fn(), scale: vi.fn(), drawImage: vi.fn() }
  vi.spyOn(HTMLCanvasElement.prototype, 'getContext').mockReturnValue(ctx as unknown as CanvasRenderingContext2D)
  const toBlob = vi.spyOn(HTMLCanvasElement.prototype, 'toBlob').mockImplementation(cb => cb(new Blob(['image'])))
  const { wrapper, img, click } = open()
  await img.trigger('load')
  const sliders = wrapper.findAll('input')
  await sliders[0].setValue(20)
  await sliders[3].setValue(60)
  await click('右转 90°')
  const preview = wrapper.get('canvas').element
  expect([preview.width, preview.height]).toEqual([600, 1600])
  expect(sliders.map(s => s.element.value)).toEqual(['40', '100', '20', '100'])
  await click('确认裁剪并上传')
  const output = toBlob.mock.contexts[0] as HTMLCanvasElement
  expect([output.width, output.height]).toEqual([720, 2560])
  expect(ctx.translate).toHaveBeenLastCalledWith(120, 960)
  expect(ctx.rotate).toHaveBeenLastCalledWith(Math.PI / 2)
  expect(ctx.scale).toHaveBeenLastCalledWith(1, 1)
  expect(wrapper.emitted('confirm')).toHaveLength(1)
  await click('左转 90°')
  expect(sliders.map(s => s.element.value)).toEqual(['20', '100', '0', '60'])
})

it('keeps original coordinates for figure annotations', async () => {
  const { wrapper, img, click } = open(true)
  await img.trigger('load')
  expect(wrapper.text()).not.toContain('右转')
  await click('确认裁剪')
  expect(wrapper.emitted('region')?.[0][0]).toMatchObject({ x: 0, y: 0, width: 1, height: 1 })
})
