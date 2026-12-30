const spaceTrashReviewValidity = Duration(minutes: 15);

bool spaceTrashReviewExpired(Duration age) => age > spaceTrashReviewValidity;
