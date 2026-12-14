###
# This source code is licensed under the terms of the
# GNU Affero General Public License found in the LICENSE file in
# the root directory of this source tree.
#
# Copyright (c) 2021-present Kaleidos INC
###

describe "CommentController", ->
    provide = null
    controller = null
    mocks = {}

    _mockTgCurrentUserService = () ->
        mocks.tgCurrentUserService = {
            getUser: sinon.stub()
        }

        provide.value "tgCurrentUserService", mocks.tgCurrentUserService

    _mockTgCheckPermissionsService = () ->
        mocks.tgCheckPermissionsService = {
            check: sinon.stub()
        }
        provide.value "tgCheckPermissionsService", mocks.tgCheckPermissionsService

    _mockTgLightboxFactory = () ->
        mocks.tgLightboxFactory = {
            create: sinon.stub()
        }

        provide.value "tgLightboxFactory", mocks.tgLightboxFactory

    _mocks = () ->
        module ($provide) ->
            provide = $provide
            _mockTgCurrentUserService()
            _mockTgCheckPermissionsService()
            _mockTgLightboxFactory()
            return null

    beforeEach ->
        module "taigaHistory"
        _mocks()

        inject ($controller) ->
            controller = $controller

        commentsCtrl = controller "CommentCtrl"

        commentsCtrl.comment = "comment"
        commentsCtrl.hiddenDeletedComment = true
        commentsCtrl.commentContent = commentsCtrl.comment

    it "show deleted Comment", () ->
        commentsCtrl = controller "CommentCtrl"
        commentsCtrl.showDeletedComment()
        expect(commentsCtrl.hiddenDeletedComment).to.be.false

    it "hide deleted Comment", () ->
        commentsCtrl = controller "CommentCtrl"

        commentsCtrl.hiddenDeletedComment = false
        commentsCtrl.hideDeletedComment()
        expect(commentsCtrl.hiddenDeletedComment).to.be.true

    it "cancel comment on keyup", () ->
        commentsCtrl = controller "CommentCtrl"
        commentsCtrl.comment = {
            id: 2
        }
        event = {
            keyCode: 27
        }
        commentsCtrl.onEditMode = sinon.stub()
        commentsCtrl.checkCancelComment(event)

        expect(commentsCtrl.onEditMode).have.been.called

    describe "comment permissions", ->
        ctrl = null

        beforeEach ->
            ctrl = controller "CommentCtrl"
            ctrl.name = "us"
            ctrl.project = {i_am_member: true, i_am_admin: false}
            ctrl.comment = {user: {pk: 7}, delete_comment_user: {pk: 8}}
            mocks.tgCurrentUserService.getUser.returns(Immutable.fromJS({id: 7}))
            mocks.tgCheckPermissionsService.check.withArgs("comment_us").returns(true)

        it "allows an author to edit but only the deleter to restore", ->
            expect(ctrl.canEditComment()).to.be.true
            expect(ctrl.canRestoreComment()).to.be.false
            ctrl.comment.delete_comment_user.pk = 7
            expect(ctrl.canRestoreComment()).to.be.true

        it "keeps versions available to a read-only member who wrote the comment", ->
            mocks.tgCheckPermissionsService.check.withArgs("comment_us").returns(false)
            expect(ctrl.canEditComment()).to.be.false
            expect(ctrl.canViewVersions()).to.be.true

        it "allows an external author to edit without access to versions", ->
            ctrl.project.i_am_member = false
            expect(ctrl.canEditComment()).to.be.true
            expect(ctrl.canViewVersions()).to.be.false

        it "allows only admins to manage another author's comment", ->
            ctrl.comment.user.pk = 9
            expect(ctrl.canEditComment()).to.be.false
            ctrl.project.i_am_admin = true
            expect(ctrl.canEditComment()).to.be.true
            expect(ctrl.canRestoreComment()).to.be.true
            expect(ctrl.canViewVersions()).to.be.true
