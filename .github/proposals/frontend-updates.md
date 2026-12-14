# Switch to Flutter and update it independently of Invoice Ninja Core releases

Invoice Ninja [announced the beta of its rebuilt desktop and mobile app](https://forum.invoiceninja.com/t/new-desktop-mobile-app-for-invoice-ninja/23445). You can [try Flutter in your browser](https://hillelcoren.github.io/admin).

On your self-hosted server, INmanage could let you switch to the bundled Flutter web app without editing the database by hand. You could switch back to your previous interface at any time.

You could get interface improvements and bug fixes before your next Core upgrade and roll back if needed. Features that rely on changes to the server API would become available once you upgrade Core too.

**What happens when you update Core?** If the release includes a newer Flutter version, INmanage would use it. If you already installed a newer version separately, INmanage would keep it when compatible and flag any unresolved compatibility issues before switching versions.

**Proposed commands** (not yet implemented)

```bash
inm frontend status
inm frontend use flutter
inm frontend check flutter
inm frontend update flutter
inm frontend update flutter --version=5.1.45
inm frontend rollback flutter
```

## Which features would you use?

- Both switching interfaces and updating Flutter independently.
- Just switching interfaces. I’d keep the Flutter version bundled with Core.
- Just updating Flutter. I already use it in the browser.
- Neither.

If you’d update Flutter separately, would you test a new release yourself or wait for confirmation that it works with your Core version?
