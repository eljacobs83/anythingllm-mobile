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
  },
  assets: ['./src/assets/fonts'],
};
