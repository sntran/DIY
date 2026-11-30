defmodule DIY.Mailer do
  @moduledoc """
  The emails of the accounts (`DIY.Accounts.UserNotifier`): the links to
  sign in and to change the email address. On Cloudflare, the adapter
  `DIY.Mailer.Cloudflare` sends them with Cloudflare Email Service
  (`sendmail.js`).
  """
  use Swoosh.Mailer, otp_app: :diy
end
