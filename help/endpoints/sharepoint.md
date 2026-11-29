# SharePoint

Archyve can read documents from a SharePoint site.

> Archyve will read Libraries libraries, but will not read Pages or Lists.

## Permissions

To connect to a SharePoint site, Archyve needs credentials for an App Registration, which can be configured in the Azure Portal.

The app registration needs one of the following as **Application** permissions (not Delegated):

- `Sites.Selected`: grants access to only the sites that are selected when giving permission

OR

- `Sites.Read.All`: grants access to all SharePoint sites in the tenant

> The former may offer better security, since the latter is so broad.

Make sure to grant admin consent for the permissions.

## Types of Content

SharePoint sites host several kinds of content:

- Document Libraries (or Drives): Archyve reads these
- Pages: Archyve does not read these
- Lists: Archyve does not read these

Archyve will only read Document Libraries.

## Library selection

A single SharePoint Endpoint in Archyve will only read a single Library.

This gives the admin more control over which content can be ingested by curators. Corporate SharePoint sites can be very broad in scope, and an admin may want to connect a SharePoint site without having to expose all of its contents.
