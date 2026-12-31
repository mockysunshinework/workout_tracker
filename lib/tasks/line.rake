namespace :line do
  namespace :rich_menu do
    desc "Create the rich menu (SPEC 4.2.5) and set it as the default. Usage: DASHBOARD_URL=https://app.example.jp/ bin/rails line:rich_menu:apply"
    task apply: :environment do
      rich_menu_id = LineRichMenu.apply!(dashboard_url: ENV["DASHBOARD_URL"])
      puts "Applied rich menu #{rich_menu_id}"
    rescue LineRichMenu::Error => e
      abort e.message
    end
  end
end
