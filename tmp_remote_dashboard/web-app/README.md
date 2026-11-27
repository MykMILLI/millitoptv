# Web app output

The dashboard server hosts the Flutter web build at `/app/`.

Build and stage it from the project root:

    flutter build web --release --base-href /app/ --no-web-resources-cdn
    # then copy the contents of build/web into tmp_remote_dashboard/web-app/

Everything except this README is ignored by git. The Docker image copies this
folder, so stage the build before building the dashboard image.
