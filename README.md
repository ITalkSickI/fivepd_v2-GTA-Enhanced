<img width="2172" height="724" alt="9e7c4d79-a726-4538-9ff9-884fa7806537" src="https://github.com/user-attachments/assets/ff4ae59f-c5d5-4111-92e0-ea371733db9e" />



FivePD v2.0 – Enhanced

I am currently working as a solo developer to port FivePD 2.0 to FiveM Enhanced. The project is still in early development, with several bugs and missing core features, including traffic stops and other essential gameplay mechanics. My long-term goal is to expand the original FivePD into a complete, standalone law enforcement framework, eliminating the need for external frameworks such as ESX or QBCore.

Project Goals:

- Full compatibility with FiveM Enhanced
- Restoration and improvement of original FivePD features
- Implementation of new and realistic law enforcement mechanics
- A fully standalone framework
- Improved performance, stability, and reliability
- Long-term development and community support

I am currently looking for motivated developers who would like to contribute to the project and help shape the future of FivePD Enhanced. Additionally, I am working on launching what aims to be the first dedicated FivePD 2.0 server for FiveM Enhanced. If you are interested in contributing, testing, becoming part of the community, or help me to create a Server, feel free to contact me!

Discord: @talksickg

## Downloads

### v2.0 FiveM Legacy Version
[https://drive.proton.me/urls/P75XQ2P3Q4#X6KjEU8HuXx0](https://drive.proton.me/urls/P75XQ2P3Q4#X6KjEU8HuXx0)

## Development

1. Navigate to the `/src/FivePD.Nui/` project/folder and execute `npm install` if the commands fails, do `npm install --force` instead
1. [Download](https://runtime.fivem.net/artifacts/fivem/build_server_windows/master/) and extract the latest recommended build of FXServer into the `/dev/FXServer/` directory
1. Change the build configuration to `Debug` via Main Menu > Build > Change Solution Configuration
1. Setup a database of your choosing, either by installing MySQL Community Server or MariaDB to your local PC, or by using one of the Docker configurations metioned in the "Databases" section
1. Make sure the value of `ui_page` is `http://localhost:4200` in your `fxmanifest.lua`
1. Run the `Start everything` configuration, or alternatively the `Start FXServer`, `Start NUI development server` and `Start static audio server` configurations

Building the solution will automatically copy all files recursively from the `FivePD.Statics` folder to the resource
folder and restart the resource.

### Databases

If you choose to run a database locally, you will need to download [MySQL Community Server](https://dev.mysql.com/downloads/mysql/) or [MariaDB](https://mariadb.org/download/?t=mariadb&p=mariadb&r=11.3.2&os=windows&cpu=x86_64&pkg=msi&mirror=heanet-ltd). Be sure to configure your database options correctly in the `general.yaml` file.

Alternatively, you can -- and should -- use one of the included Docker configurations. In order to do so, download [Docker Desktop](https://www.docker.com/products/docker-desktop/) and choose either "Run MySQL" or "Run MariaDB" in the run configuration dropdown.

- Host: localhost
- Username: root
- Password root
- Port: 3306 (MySQL) 3307 (MariaDB)

### Database Infrastructure

The project uses **Dapper** as the micro-ORM for database interactions. Custom SQL queries are constructed using the internal `SqlBuilder` (see `src/FivePD.Server/Database/Sql/SqlBuilder.cs`).

Database schema migrations are handled via a custom implementation. To manage table structures, we use `TableBuilder`. An example of the current schema definition can be found in `src/FivePD.Server/Database/Migrations/Initial20251228.cs`.

## Localization

Make sure that all keys end with one of the following words, so we can extend them in the future if needed. There are
some sentences where this doesn't make sense, for example *UI.LABEL.CITIZEN_DATABASE* or *UI.LABEL.DIRECTION.NEXT*. In
these cases we don't want to have more options other than the basic form, so we can omit the endings listed below.

```
SINGULAR, PLURAL, TITLE, DESCRIPTION, HELP_LABEL
```

### Updating

1. Edit the `FivePD.Localization/Localization/en-US.json` file
1. Run the `Build localization` configuration

It'll output the files to `FivePD.Statics/Localizations`.
In case you need the new localization file to be loaded on the server just build the solution again.

## Production

1. Select the Release solution configuration
1. Build the solution. Will output to `build-public`
1. Run the `Build localization` configuration to generate the optimized localization file. Will output
   to `FivePD.Statics/Localizations`.
1. Run `npm run build` in the `FivePD.Nui` project. Will output to `FivePD.Nui/dist`
1. Copy all files from `FivePD.Nui/dist/browser` to `build-public/Libraries/FivePD.Nui`
1. In the `fxmanifest.lua` change the `ui_page` value to `Libraries/FivePD.Nui/index.html`
