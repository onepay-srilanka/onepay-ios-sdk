Pod::Spec.new do |s|
  s.name             = 'OnepayIPG'
  s.version          = '1.0.0'
  s.summary          = 'Payment sheet for Onepay Internet Payment Gateway Sri Lanka.'
  s.description      = <<-DESC
A ready-made payment sheet for iOS apps using Onepay Internet Payment Gateway
Sri Lanka: cards with 3-D Secure, the hosted card page, FriMi and Qplus
wallets and bank card discounts, with results always confirmed by Onepay.
                       DESC
  s.homepage         = 'https://www.onepay.lk'
  s.license          = { :type => 'MIT', :file => 'LICENSE' }
  s.author           = 'Onepay'
  s.source           = { :git => 'https://github.com/onepay-srilanka/onepay-ipg-ios-sdk.git', :tag => s.version.to_s }
  s.ios.deployment_target = '15.0'
  s.swift_version    = '5.9'
  s.source_files     = 'Sources/OnepayIPG/**/*.swift'
  s.resource_bundles = {
    'OnepayIPG' => [
      'Sources/OnepayIPG/Resources/Media.xcassets',
      'Sources/OnepayIPG/Resources/Fonts/*.{ttf,txt}',
      'Sources/OnepayIPG/Resources/PrivacyInfo.xcprivacy',
    ]
  }
  s.frameworks       = 'UIKit', 'SwiftUI', 'WebKit', 'CoreImage'
  s.dependency 'OnepayIPGCore', s.version.to_s
end
