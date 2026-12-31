const fs = require('fs');
const path = require('path');

const hasFirebaseConfig = fs.existsSync(path.join(__dirname, 'ios/GoogleService-Info.plist'));

module.exports = {
  project: {
    ios: {},
    android: {},
  },
  dependencies: {
    // The app uses @dr.pogodin/react-native-fs. The original it was forked from defines some of the same
    // Objective-C classes, which collide at link time on iOS.
    'react-native-fs': {
      platforms: {
        ios: null,
      },
    },
    // Its build step uploads debug symbols, and fails the build without a Firebase config. Run `pod install` again
    // after adding or removing the config.
    ...(hasFirebaseConfig
      ? {}
      : {
          '@react-native-firebase/crashlytics': {
            platforms: {
              ios: {scriptPhases: []},
            },
          },
        }),
  },
  assets: ['./src/assets/fonts'],
};
