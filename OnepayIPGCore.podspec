Pod::Spec.new do |s|
  s.name             = 'OnepayIPGCore'
  s.module_name      = 'OnepayCore'
  s.version          = '1.0.0'
  s.summary          = 'Onepay IPG API client and payment state machine (no UI).'
  s.description      = <<-DESC
Models, API client, card encryption and the payment state machine behind the
Onepay IPG payment sheet. Use the OnepayIPG pod for the ready-made sheet.
                       DESC
  s.homepage         = 'https://www.onepay.lk'
  s.license          = { :type => 'MIT', :file => 'LICENSE' }
  s.author           = 'Onepay'
  s.source           = { :git => 'https://github.com/onepay-srilanka/onepay-ipg-ios-sdk.git', :tag => s.version.to_s }
  s.ios.deployment_target = '15.0'
  s.swift_version    = '5.9'
  s.source_files     = 'Sources/OnepayCore/**/*.swift'
  s.frameworks       = 'Foundation', 'Security'
end
