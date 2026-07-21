class PwaController < ApplicationController
  skip_authentication
  # The service worker response is application/javascript served via a plain
  # same-origin GET (navigator.serviceWorker.register), not an XHR request, so
  # Rails' default cross-origin-javascript-response check would otherwise 422 it.
  skip_forgery_protection

  def manifest
    # Force JSON format to avoid MissingTemplate errors when browsers request /manifest
    # with HTML Accept headers (Safari Mobile does this for PWA manifest discovery)
    render "pwa/manifest", formats: [ :json ], content_type: "application/manifest+json"
  end

  def service_worker
    # Explicitly render JS template to avoid format negotiation issues
    render "pwa/service-worker", formats: [ :js ], content_type: "application/javascript"
  end
  # Renders app/views/pwa/service-worker.js with content type application/javascript

  def offline
    # Self-contained (no external CSS/JS) branded shell, cached by the service
    # worker while online and served back when the network is unreachable.
    render "pwa/offline", layout: false
  end
end
