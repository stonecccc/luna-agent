import Foundation

extension LunaMermaidHTMLBuilder {
    static func stageViewportCSS(isDark: Bool, isFullScreen: Bool, bg: String, fg: String) -> String {
        """
        <style>
          :root { color-scheme: \(isDark ? "dark" : "light"); }
          html, body {
            margin: 0;
            padding: 0;
            width: 100%;
            height: 100%;
            background: \(bg);
            color: \(fg);
            font-family: -apple-system, BlinkMacSystemFont, "SF Pro Text", "PingFang SC", "Hiragino Sans GB", sans-serif;
            overflow: hidden;
            -webkit-user-select: none;
            user-select: none;
            touch-action: none;
          }
          #viewport {
            position: relative;
            width: 100%;
            height: 100%;
            overflow: hidden;
            \(isFullScreen ? "cursor: grab;" : "cursor: pointer;")
          }
          #viewport.dragging { cursor: grabbing; }
          #stage {
            position: absolute;
            top: 0;
            left: 0;
            transform-origin: 0 0;
            will-change: transform;
            display: inline-block;
          }
          #stage svg {
            display: block;
            overflow: visible;
          }
          #stage svg text,
          #stage svg tspan,
          #stage svg .nodeLabel,
          #stage svg .edgeLabel,
          #stage svg .label {
            font-family: -apple-system, BlinkMacSystemFont, "SF Pro Text", "PingFang SC", "Hiragino Sans GB", sans-serif !important;
          }
        </style>
        """
    }

    static var viewportTransformAndExportJS: String {
        """
          let naturalW = 600;
          let naturalH = 360;
          let fitScale = 1.0;
          let currentScale = 1.0;
          let tx = 0;
          let ty = 0;
          const MIN_REL = 0.5;
          const MAX_REL = 6.0;

          function applyTransform(animated) {
            stage.style.transition = animated ? 'transform 0.18s cubic-bezier(0.22, 1, 0.36, 1)' : 'none';
            stage.style.transform = 'translate3d(' + tx.toFixed(2) + 'px,' + ty.toFixed(2) + 'px,0) scale(' + currentScale.toFixed(4) + ')';
            if (IS_FULLSCREEN && fitScale > 0) {
              post({ type: 'zoom', scale: currentScale / fitScale });
            }
          }

          function clampPan() {
            const vw = viewport.clientWidth || window.innerWidth || 320;
            const vh = viewport.clientHeight || window.innerHeight || 240;
            const sw = naturalW * currentScale;
            const sh = naturalH * currentScale;
            const margin = 48;
            if (sw <= vw) {
              tx = (vw - sw) * 0.5;
            } else {
              tx = Math.min(margin, Math.max(vw - sw - margin, tx));
            }
            if (sh <= vh) {
              ty = (vh - sh) * 0.5;
            } else {
              ty = Math.min(margin, Math.max(vh - sh - margin, ty));
            }
          }

          function fitToViewport(animated) {
            const vw = Math.max(160, viewport.clientWidth || window.innerWidth || 320);
            const vh = Math.max(160, viewport.clientHeight || window.innerHeight || 240);
            const pad = IS_FULLSCREEN ? 24 : 16;
            const availW = Math.max(80, vw - pad * 2);
            const availH = Math.max(80, vh - pad * 2);

            if (IS_FULLSCREEN) {
              fitScale = Math.min(availW / naturalW, availH / naturalH, 1.8);
              fitScale = Math.max(0.12, fitScale);
              currentScale = fitScale;
              tx = (vw - naturalW * currentScale) * 0.5;
              ty = (vh - naturalH * currentScale) * 0.5;
              applyTransform(!!animated);
            } else {
              const inlineScale = Math.min(availW / naturalW, 1.0);
              const fittedH = Math.ceil(naturalH * inlineScale + pad * 2);
              const targetBoxH = Math.min(Math.max(fittedH, 100), 420);
              const finalScale = Math.min(availW / naturalW, (targetBoxH - pad * 2) / naturalH, 1.0);
              fitScale = finalScale;
              currentScale = finalScale;
              tx = (vw - naturalW * currentScale) * 0.5;
              ty = (targetBoxH - naturalH * currentScale) * 0.5;
              applyTransform(false);
              post({
                type: 'ready',
                height: fittedH,
                width: naturalW,
                isLarge: finalScale < 0.72,
                isWide: (naturalW / Math.max(1, naturalH)) > 1.45
              });
            }
          }

          function zoomAround(newScale, cx, cy, animated) {
            const minS = fitScale * MIN_REL;
            const maxS = fitScale * MAX_REL;
            const clamped = Math.min(maxS, Math.max(minS, newScale));
            const ratio = clamped / currentScale;
            tx = cx - (cx - tx) * ratio;
            ty = cy - (cy - ty) * ratio;
            currentScale = clamped;
            clampPan();
            applyTransform(animated);
          }

          window.__lunaMermaidZoomIn = function() {
            const vw = viewport.clientWidth || window.innerWidth;
            const vh = viewport.clientHeight || window.innerHeight;
            zoomAround(currentScale * 1.3, vw * 0.5, vh * 0.5, true);
          };
          window.__lunaMermaidZoomOut = function() {
            const vw = viewport.clientWidth || window.innerWidth;
            const vh = viewport.clientHeight || window.innerHeight;
            zoomAround(currentScale / 1.3, vw * 0.5, vh * 0.5, true);
          };
          window.__lunaMermaidReset = function() {
            fitToViewport(true);
          };

          window.__lunaMermaidExportPNG = function() {
            try {
              const svg = stage.querySelector('svg');
              if (!svg) { post({ type: 'exportFallback' }); return; }
              const clone = svg.cloneNode(true);
              clone.setAttribute('xmlns', 'http://www.w3.org/2000/svg');
              clone.setAttribute('width', String(Math.ceil(naturalW)));
              clone.setAttribute('height', String(Math.ceil(naturalH)));
              const pad = 24;
              const outW = Math.ceil(naturalW + pad * 2);
              const outH = Math.ceil(naturalH + pad * 2);
              const scale = Math.min(3, Math.max(1.5, Math.floor(2800 / Math.max(outW, outH)) || 2));
              const serializer = new XMLSerializer();
              const svgStr = serializer.serializeToString(clone);
              const img = new Image();
              img.onload = function() {
                try {
                  const canvas = document.createElement('canvas');
                  canvas.width = Math.ceil(outW * scale);
                  canvas.height = Math.ceil(outH * scale);
                  const ctx = canvas.getContext('2d');
                  ctx.fillStyle = BG_COLOR;
                  ctx.fillRect(0, 0, canvas.width, canvas.height);
                  ctx.scale(scale, scale);
                  ctx.drawImage(img, pad, pad, naturalW, naturalH);
                  const dataUrl = canvas.toDataURL('image/png');
                  post({ type: 'export', dataUrl: dataUrl });
                } catch (_) {
                  post({ type: 'exportFallback' });
                }
              };
              img.onerror = function() { post({ type: 'exportFallback' }); };
              img.src = 'data:image/svg+xml;charset=utf-8,' + encodeURIComponent(svgStr);
            } catch (_) {
              post({ type: 'exportFallback' });
            }
          };

        """
    }

    static var fullscreenGesturesAndResizeJS: String {
        """
          if (IS_FULLSCREEN) {
            // 1) 鼠标拖拽平移 + 滚轮/触控板缩放 + 双击缩放复位
            let dragging = false;
            let lastX = 0, lastY = 0;

            viewport.addEventListener('mousedown', function(e) {
              if (e.button !== 0) return;
              dragging = true;
              lastX = e.clientX;
              lastY = e.clientY;
              viewport.classList.add('dragging');
            });
            window.addEventListener('mousemove', function(e) {
              if (!dragging) return;
              tx += (e.clientX - lastX);
              ty += (e.clientY - lastY);
              lastX = e.clientX;
              lastY = e.clientY;
              clampPan();
              applyTransform(false);
            });
            window.addEventListener('mouseup', function() {
              dragging = false;
              viewport.classList.remove('dragging');
            });

            viewport.addEventListener('wheel', function(e) {
              e.preventDefault();
              const rect = viewport.getBoundingClientRect();
              const cx = e.clientX - rect.left;
              const cy = e.clientY - rect.top;
              if (e.ctrlKey || e.metaKey || Math.abs(e.deltaY) >= Math.abs(e.deltaX)) {
                const factor = Math.exp(-e.deltaY * (e.ctrlKey ? 0.012 : 0.0025));
                zoomAround(currentScale * factor, cx, cy, false);
              } else {
                tx -= e.deltaX;
                ty -= e.deltaY;
                clampPan();
                applyTransform(false);
              }
            }, { passive: false });

            // macOS 触控板双指捏合（WebKit gesture 事件兼容）
            let gestureStartScale = 1.0;
            viewport.addEventListener('gesturestart', function(e) {
              e.preventDefault();
              gestureStartScale = currentScale;
            }, { passive: false });
            viewport.addEventListener('gesturechange', function(e) {
              e.preventDefault();
              const rect = viewport.getBoundingClientRect();
              const cx = (typeof e.clientX === 'number' && e.clientX > 0) ? (e.clientX - rect.left) : (rect.width * 0.5);
              const cy = (typeof e.clientY === 'number' && e.clientY > 0) ? (e.clientY - rect.top) : (rect.height * 0.5);
              zoomAround(gestureStartScale * (e.scale || 1), cx, cy, false);
            }, { passive: false });
            viewport.addEventListener('gestureend', function(e) {
              e.preventDefault();
            }, { passive: false });

            viewport.addEventListener('dblclick', function(e) {
              const rect = viewport.getBoundingClientRect();
              const cx = e.clientX - rect.left;
              const cy = e.clientY - rect.top;
              if (currentScale > fitScale * 1.15) {
                fitToViewport(true);
              } else {
                zoomAround(fitScale * 2.4, cx, cy, true);
              }
            });

            // 2) iOS / 触屏：单指平移 + 双指捏合无级缩放 + 双击自适应/放大
            let touchMode = 'none';
            let prevDist = 0;
            let prevMidX = 0, prevMidY = 0;
            let lastTapTime = 0, lastTapX = 0, lastTapY = 0;
            let movedDuringTouch = false;

            function touchDist(t0, t1) {
              return Math.hypot(t1.clientX - t0.clientX, t1.clientY - t0.clientY);
            }

            viewport.addEventListener('touchstart', function(e) {
              if (e.touches.length === 1) {
                touchMode = 'pan';
                movedDuringTouch = false;
                lastX = e.touches[0].clientX;
                lastY = e.touches[0].clientY;
              } else if (e.touches.length === 2) {
                touchMode = 'pinch';
                movedDuringTouch = true;
                prevDist = Math.max(10, touchDist(e.touches[0], e.touches[1]));
                prevMidX = (e.touches[0].clientX + e.touches[1].clientX) * 0.5;
                prevMidY = (e.touches[0].clientY + e.touches[1].clientY) * 0.5;
              }
            }, { passive: true });

            viewport.addEventListener('touchmove', function(e) {
              e.preventDefault();
              if (touchMode === 'pan' && e.touches.length === 1) {
                const dx = e.touches[0].clientX - lastX;
                const dy = e.touches[0].clientY - lastY;
                if (Math.abs(dx) > 3 || Math.abs(dy) > 3) movedDuringTouch = true;
                tx += dx;
                ty += dy;
                lastX = e.touches[0].clientX;
                lastY = e.touches[0].clientY;
                clampPan();
                applyTransform(false);
              } else if (e.touches.length === 2) {
                touchMode = 'pinch';
                const d = Math.max(10, touchDist(e.touches[0], e.touches[1]));
                const midX = (e.touches[0].clientX + e.touches[1].clientX) * 0.5;
                const midY = (e.touches[0].clientY + e.touches[1].clientY) * 0.5;
                const factor = d / prevDist;
                tx += (midX - prevMidX);
                ty += (midY - prevMidY);
                const rect = viewport.getBoundingClientRect();
                zoomAround(currentScale * factor, midX - rect.left, midY - rect.top, false);
                prevDist = d;
                prevMidX = midX;
                prevMidY = midY;
              }
            }, { passive: false });

            viewport.addEventListener('touchend', function(e) {
              if (e.touches.length === 0) {
                if (touchMode === 'pan' && !movedDuringTouch && e.changedTouches.length === 1) {
                  const now = Date.now();
                  const t = e.changedTouches[0];
                  if (now - lastTapTime < 320 && Math.hypot(t.clientX - lastTapX, t.clientY - lastTapY) < 40) {
                    const rect = viewport.getBoundingClientRect();
                    if (currentScale > fitScale * 1.15) {
                      fitToViewport(true);
                    } else {
                      zoomAround(fitScale * 2.5, t.clientX - rect.left, t.clientY - rect.top, true);
                    }
                    lastTapTime = 0;
                  } else {
                    lastTapTime = now;
                    lastTapX = t.clientX;
                    lastTapY = t.clientY;
                  }
                }
                touchMode = 'none';
              } else if (e.touches.length === 1) {
                touchMode = 'pan';
                lastX = e.touches[0].clientX;
                lastY = e.touches[0].clientY;
              }
            }, { passive: true });
          }

          window.addEventListener('resize', function() {
            if (naturalW > 0 && naturalH > 0) fitToViewport(false);
          });

        """
    }

    static func renderDiagramJS(themeJS: String) -> String {
        """
          async function renderDiagram() {
            const timeoutId = setTimeout(function() {
              if (!stage.querySelector('svg')) post({ type: 'error', reason: '流程图绘制超时，已为你保留原文' });
            }, 8000);
            try {
              if (!window.mermaid) {
                clearTimeout(timeoutId);
                post({ type: 'error', reason: '绘图组件暂未就绪，已为你保留原文' });
                return;
              }
              mermaid.initialize(\(themeJS));
        \(renderDiagramMountAndLayoutJS)
            } catch (err) {
              clearTimeout(timeoutId);
              post({ type: 'error', reason: formatFriendlyError(err) });
            }
          }

          if (document.readyState === 'loading') {
            document.addEventListener('DOMContentLoaded', renderDiagram);
          } else {
            renderDiagram();
          }
        """
    }

    private static var renderDiagramMountAndLayoutJS: String {
        """
              let rendered = null;
              try {
                rendered = await mermaid.render('luna-mermaid-svg', RAW_CODE);
              } catch (firstErr) {
                const cleaned = sanitizeCode(RAW_CODE);
                try {
                  rendered = await mermaid.render('luna-mermaid-svg-fallback', cleaned);
                } catch (secondErr) {
                  throw secondErr || firstErr;
                }
              }

              clearTimeout(timeoutId);
              if (!rendered || !rendered.svg) {
                post({ type: 'error', reason: '这张流程图暂时画不出来，已为你保留原文' });
                return;
              }

              stage.innerHTML = rendered.svg;
              const svg = stage.querySelector('svg');
              if (!svg) {
                post({ type: 'error', reason: '这张流程图暂时画不出来，已为你保留原文' });
                return;
              }

              svg.removeAttribute('style');
              let vb = svg.viewBox && svg.viewBox.baseVal;
              if (vb && vb.width > 0 && vb.height > 0) {
                naturalW = vb.width;
                naturalH = vb.height;
              } else {
                const box = svg.getBBox ? svg.getBBox() : { x: 0, y: 0, width: 600, height: 360 };
                naturalW = Math.max(120, box.width + 20);
                naturalH = Math.max(80, box.height + 20);
                svg.setAttribute('viewBox', (box.x - 10) + ' ' + (box.y - 10) + ' ' + naturalW + ' ' + naturalH);
              }
              svg.setAttribute('width', String(Math.ceil(naturalW)));
              svg.setAttribute('height', String(Math.ceil(naturalH)));

              fitToViewport(false);
              if (IS_FULLSCREEN) {
                post({
                  type: 'ready',
                  height: naturalH,
                  width: naturalW,
                  isLarge: false,
                  isWide: (naturalW / Math.max(1, naturalH)) > 1.45
                });
              }
              setTimeout(function() {
                if (naturalW > 0 && naturalH > 0) fitToViewport(false);
              }, 60);
        """
    }

    static var poolHostCSS: String {
        """
        <style>
          html, body {
            margin: 0;
            padding: 0;
            background: transparent;
            font-family: -apple-system, BlinkMacSystemFont, "SF Pro Text", "PingFang SC", "Hiragino Sans GB", sans-serif;
          }
          #pool-stage {
            position: absolute;
            top: 0;
            left: 0;
            visibility: hidden;
          }
          #pool-stage svg text,
          #pool-stage svg tspan,
          #pool-stage svg .nodeLabel,
          #pool-stage svg .edgeLabel,
          #pool-stage svg .label {
            font-family: -apple-system, BlinkMacSystemFont, "SF Pro Text", "PingFang SC", "Hiragino Sans GB", sans-serif !important;
          }
        </style>
        """
    }

    static var poolRenderFunctionJS: String {
        """
          window.__lunaPoolRender = async function(reqId, rawCode, isDark) {
            try {
              if (!window.mermaid) {
                post({ type: 'poolError', id: reqId, reason: '绘图组件暂未就绪，已为你保留原文' });
                return;
              }
              const bg = isDark ? '#1C1C1E' : '#FFFFFF';
              mermaid.initialize(isDark ? DARK_CFG : LIGHT_CFG);

              let rendered = null;
              try {
                rendered = await mermaid.render('luna-pool-svg-' + reqId, rawCode);
              } catch (firstErr) {
                const cleaned = sanitizeCode(rawCode);
                try {
                  rendered = await mermaid.render('luna-pool-svg-fb-' + reqId, cleaned);
                } catch (secondErr) {
                  throw secondErr || firstErr;
                }
              }

              if (!rendered || !rendered.svg) {
                post({ type: 'poolError', id: reqId, reason: '这张流程图暂时画不出来，已为你保留原文' });
                return;
              }

              stage.innerHTML = rendered.svg;
              const svg = stage.querySelector('svg');
              if (!svg) {
                post({ type: 'poolError', id: reqId, reason: '这张流程图暂时画不出来，已为你保留原文' });
                return;
              }

              svg.removeAttribute('style');
              let naturalW = 600;
              let naturalH = 360;
              const vb = svg.viewBox && svg.viewBox.baseVal;
              if (vb && vb.width > 0 && vb.height > 0) {
                naturalW = vb.width;
                naturalH = vb.height;
              } else {
                const box = svg.getBBox ? svg.getBBox() : { x: 0, y: 0, width: 600, height: 360 };
                naturalW = Math.max(120, box.width + 20);
                naturalH = Math.max(80, box.height + 20);
                svg.setAttribute('viewBox', (box.x - 10) + ' ' + (box.y - 10) + ' ' + naturalW + ' ' + naturalH);
              }
              svg.setAttribute('xmlns', 'http://www.w3.org/2000/svg');
              svg.setAttribute('width', String(Math.ceil(naturalW)));
              svg.setAttribute('height', String(Math.ceil(naturalH)));

              const pad = 16;
              const outW = Math.ceil(naturalW + pad * 2);
              const outH = Math.ceil(naturalH + pad * 2);
              const scale = Math.min(3, Math.max(1.5, Math.floor(2400 / Math.max(outW, outH)) || 2));
              const serializer = new XMLSerializer();
              const svgStr = serializer.serializeToString(svg);
              stage.innerHTML = '';

              const img = new Image();
              img.onload = function() {
                try {
                  const canvas = document.createElement('canvas');
                  canvas.width = Math.ceil(outW * scale);
                  canvas.height = Math.ceil(outH * scale);
                  const ctx = canvas.getContext('2d');
                  ctx.fillStyle = bg;
                  ctx.fillRect(0, 0, canvas.width, canvas.height);
                  ctx.scale(scale, scale);
                  ctx.drawImage(img, pad, pad, naturalW, naturalH);
                  const dataUrl = canvas.toDataURL('image/png');
                  post({ type: 'poolDone', id: reqId, width: naturalW, height: naturalH, dataUrl: dataUrl });
                } catch (e) {
                  post({ type: 'poolError', id: reqId, reason: '这张流程图暂时画不出来，已为你保留原文' });
                }
              };
              img.onerror = function() {
                post({ type: 'poolError', id: reqId, reason: '这张流程图暂时画不出来，已为你保留原文' });
              };
              img.src = 'data:image/svg+xml;charset=utf-8,' + encodeURIComponent(svgStr);
            } catch (err) {
              stage.innerHTML = '';
              post({ type: 'poolError', id: reqId, reason: formatFriendlyError(err) });
            }
          };
        """
    }
}
