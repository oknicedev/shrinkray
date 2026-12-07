// shrinkray.oknice.dev is the app's old name: send it, path and query included,
// to shrinktank.oknice.dev. Everything else is the static site in ./site.
const OLD_HOST = "shrinkray.oknice.dev";
const NEW_HOST = "shrinktank.oknice.dev";

export default {
  async fetch(request, env) {
    const url = new URL(request.url);
    if (url.hostname === OLD_HOST) {
      url.hostname = NEW_HOST;
      return Response.redirect(url.toString(), 301);
    }
    return env.ASSETS.fetch(request);
  },
};
