import {
  AdditiveBlending, BufferGeometry, CatmullRomCurve3, DoubleSide,
  Float32BufferAttribute, Mesh, PerspectiveCamera, PlaneGeometry, Points,
  Scene, ShaderMaterial, Vector2, Vector3, WebGLRenderer,
} from 'three'

// The control points are fractions of the hero canvas, with depth towards the viewer.
type Point = [number, number, number]
const mint = new Vector3(0.25, 1, 0.76)
const indigo = new Vector3(0.52, 0.55, 1)

export function drawGraph(canvas: HTMLCanvasElement, motion: MediaQueryList) {
  const renderer = new WebGLRenderer({ canvas, alpha: true, antialias: true })
  const scene = new Scene()
  const camera = new PerspectiveCamera(2 * Math.atan(0.5) * 180 / Math.PI, 1, 0.1, 3)
  camera.position.z = 1
  const pointer = new Vector2()
  const shared = {
    time: { value: 0 },
    tilt: { value: new Vector2() },
    scale: { value: 1 },
  }

  // A twisted sheet carries the fine strands. The central rail stays on the
  // curve so the commit rings and branch references always line up.
  function lane(points: Point[], tint: Vector3, width: number, twist: number, intensity: number) {
    const path = new CatmullRomCurve3(points.map(point => new Vector3(...point)), false, 'catmullrom')
    const sheet = new PlaneGeometry(1, 1, 160, 32)
    const { position, uv } = sheet.attributes
    for (let i = 0; i < position.count; i++) {
      const { x, y, z } = path.getPoint(uv.getX(i))
      position.setXYZ(i, (x - 0.5) * (1 - z), (0.5 - y) * (1 - z), z)
    }

    const material = new ShaderMaterial({
      side: DoubleSide, transparent: true, premultipliedAlpha: true, blending: AdditiveBlending, depthWrite: false,
      uniforms: {
        ...shared, tint: { value: tint }, width: { value: width },
        twist: { value: twist }, intensity: { value: intensity },
      },
      vertexShader: `
        uniform float time, width, twist;
        uniform vec2 tilt;
        varying vec2 ribbon;
        varying float light;
        void main() {
          float t = uv.x, v = uv.y * 2. - 1.;
          float angle = t * 10. + twist + .32 * sin(time * .4 + t * 5.);
          float spread = width * v * (.86 + .14 * cos(t * 19. + twist));
          vec3 p = position;
          p.z += spread * sin(angle);
          p.y += spread * (.8 * cos(angle) + .38 * v + .22 * sin(t * 13. + time * .5));
          p.x += spread * .23 * sin(t * 9. + twist);
          p.xy += tilt * (p.z - position.z) * .43;
          ribbon = vec2(t, v);
          light = .74 + .26 * sin(angle * 1.8 - v + time * .3);
          gl_Position = projectionMatrix * modelViewMatrix * vec4(p, 1.);
        }`,
      fragmentShader: `
        uniform float time, intensity, twist;
        uniform vec3 tint;
        varying vec2 ribbon;
        varying float light;
        void main() {
          float t = ribbon.x, v = ribbon.y, d = abs(v);
          float u = v * 22. + .24 * sin(t * 19. + v * 7. + twist + .3 * time);
          float frequency = fwidth(u);
          float fibre = 1. - smoothstep(.01, .04 + frequency * .5, abs(fract(u) - .5));
          fibre = mix(fibre, .13, smoothstep(.3, .94, frequency));
          float glint = pow(max(0., cos(t * 19. - time * 1.3 + floor(u) * 37.)), 18.);
          float wisps = fibre * (.32 + glint) * (1. - d) * light;
          float haze = .073 * pow(1. - d, 3.) + .12 * exp(-22. * d);
          float rail = 1. - smoothstep(0., .005 + fwidth(v) * .95, d);
          float pulse = pow(max(0., cos(t * 16. - time * 1.6 + twist)), 45.);
          vec3 colour = tint * (wisps + haze + rail * (.92 + pulse));
          colour += vec3(.45) * (rail * (.44 + pulse) + glint * wisps);
          gl_FragColor = vec4(colour * intensity, intensity * (haze + wisps + rail));
        }`,
    })
    scene.add(new Mesh(sheet, material))
  }

  lane([[-.1,.12,0],[.04,.31,-.1],[.16,.41,0],[.24,.51,.05],[.34,.64,-.1],[.51,.73,0],[.7,.94,0]], mint, .155, .1, 1)
  lane([[-.1,.71,0],[.04,.62,.1],[.18,.54,-.12],[.3,.625,0],[.48,.75,.1],[.63,.95,0]], mint, .165, 3.5, .68)
  lane([[-.1,.35,0],[.04,.31,-.1],[.15,.52,.08],[.27,.59,0],[.43,.78,0]], mint, .105, 2.7, .38)
  lane([[1.12,.03,0],[.96,.23,-.08],[.84,.36,0],[.77,.49,.06],[.68,.57,-.1],[.57,.69,.08],[.35,.86,0]], indigo, .17, 1.5, 1)
  lane([[1.12,.69,0],[.96,.53,.02],[.86,.51,-.1],[.73,.62,.08],[.57,.69,.08],[.39,.9,0]], mint, .137, 4.1, .82)
  lane([[1.08,.29,0],[.96,.3,0],[.84,.36,0],[.76,.59,-.1],[.63,.69,0],[.4,.86,0]], indigo, .09, .8, .47)

  // Draw the ringed tips, ordinary commits and distant specks in one pass.
  const dots = new BufferGeometry()
  const positions: number[] = [], colours: number[] = [], sizes: number[] = []
  function dot(x: number, y: number, colour: Vector3, size: number) {
    positions.push(x - .5, .5 - y, 0)
    colours.push(...colour.toArray())
    sizes.push(size)
  }
  dot(.16, .41, mint, 76)
  dot(.04, .31, mint, 38)
  dot(.24, .51, mint, 34)
  dot(.18, .54, mint, 36)
  dot(.84, .36, indigo, 76)
  dot(.96, .23, indigo, 36)
  dot(.68, .57, indigo, 38)
  dot(.86, .51, mint, 42)
  for (let i = 0; i < 950; i++) {
    const x = Math.random(), y = Math.random()
    if (x > .27 && x < .73 && y < .57) continue
    dot(x, y, x > .7 ? indigo : mint, 1 + Math.random() ** 4 * 4)
  }
  dots.setAttribute('position', new Float32BufferAttribute(positions, 3))
  dots.setAttribute('tint', new Float32BufferAttribute(colours, 3))
  dots.setAttribute('size', new Float32BufferAttribute(sizes, 1))
  scene.add(new Points(dots, new ShaderMaterial({
    uniforms: shared, depthWrite: false, transparent: true,
    vertexShader: `
      attribute vec3 tint;
      attribute float size;
      uniform float scale, time;
      uniform vec2 tilt;
      varying vec3 colour;
      varying float diameter;
      void main() {
        diameter = size;
        vec3 p = position;
        colour = tint;
        if (size < 6.) {
          p.xy += .003 * size * (tilt + vec2(sin(time * .3 + p.y * 13.), cos(time * .2 + p.x * 20.)));
          colour *= .52 + .32 * sin(time + p.x * 225.);
        }
        gl_PointSize = size * scale;
        gl_Position = projectionMatrix * modelViewMatrix * vec4(p, 1.);
      }`,
    fragmentShader: `
      varying vec3 colour;
      varying float diameter;
      void main() {
        float d = length(gl_PointCoord - .5);
        if (diameter < 6.) {
          gl_FragColor = vec4(colour, .8 * (1. - smoothstep(.02, .5, d)));
        } else {
          float ring = 1. - smoothstep(.007, .021, abs(d - .12));
          float core = 1. - smoothstep(.047, .067, d);
          float glow = exp(-9. * d);
          vec3 ink = mix(colour * glow, colour + vec3(.26), max(ring, core));
          gl_FragColor = vec4(ink, max(1. - smoothstep(.13, .16, d), glow * 2.));
        }
      }`,
  })))

  let visible = false
  let frame = 0
  let last = 0
  function render(now: number) {
    if (visible && !motion.matches && !document.hidden) frame = requestAnimationFrame(render)
    if (now && now - last < 1000 / 30) return
    last = now
    shared.time.value = motion.matches ? 0 : now / 1000
    shared.tilt.value.lerp(pointer, 0.09)
    renderer.render(scene, camera)
  }
  function restart() {
    cancelAnimationFrame(frame)
    render(0)
  }
  new ResizeObserver(() => {
    const ratio = Math.min(devicePixelRatio, 1.75)
    renderer.setDrawingBufferSize(canvas.clientWidth, canvas.clientHeight, ratio)
    shared.scale.value = ratio * Math.min(1, canvas.clientWidth / 930)
    restart()
  }).observe(canvas)
  new IntersectionObserver(([entry]) => {
    visible = entry.isIntersecting
    restart()
  }).observe(canvas)
  document.addEventListener('visibilitychange', restart)
  motion.addEventListener('change', restart)
  window.addEventListener('pointermove', event => {
    if (!motion.matches && visible) pointer.set(event.clientX / innerWidth - .5, .5 - event.clientY / innerHeight)
  })
}
